"""The guardrails' guard: a Lambda that EventBridge Scheduler runs every 5
minutes, outside any instance, so it works while the monitoring node is off and
whatever started an instance. Each check is on only when its CONFIG key is set.

- sweep: every task instance (tag Purpose = the task purpose) older than its
  MaxLifetimeHours plus the setup headroom is terminated, gets a `swept` run
  record in the records bucket, and is posted to the pipeline route. An
  instance without a usable MaxLifetimeHours tag is held to default_max_hours.
- unaccounted: a running instance that no Jaws stack or `task run` started is a
  critical problem on the host route. A task instance is accounted for when its
  run's `started` record exists; any other instance when its tags match
  accounted_tags (every key, with one of its values). Instances younger than
  grace_minutes are not judged yet: `task run` writes its record seconds after
  the launch.
- sustained_vcpus: more than `vcpus` running for longer than `hours`, whatever
  runs them, is a critical problem on the host route.

A problem posts once, again every 4 hours while it lasts, and once when it
resolves. The state lives in an SSM parameter, saved only after every post went
through, so a failed post is retried on the next run. A sweep's post is an
event, not a problem: it is posted once, and a failed post fails the run (the
instance is already terminated and its record written).

Standard library plus boto3 (imported only by default_clients).
"""

from __future__ import annotations

import json
import os
import re
import urllib.request
from datetime import datetime, timedelta, timezone
from typing import Any, Callable, Dict, Iterable, List, Optional, Tuple

REPEAT_HOURS = 4
LIVE_STATES = ("pending", "running")
SWEEPABLE_STATES = ("pending", "running", "stopping", "stopped")
#: The runs-1 schema (jaws.run_records): one JSON object per event of a task run.
SCHEMA = "runs-1"
JOIN_TAGS = ("RunId", "TaskId")
_KEY_PART = re.compile(r"[^A-Za-z0-9._-]")


# ------------------------------------------------------------------ helpers
def _iso(moment: datetime) -> str:
    return moment.astimezone(timezone.utc).isoformat()


def timestamp(moment: datetime) -> str:
    """An ISO 8601 UTC time to the second, as the run records carry it."""
    return moment.astimezone(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def tags_of(instance: dict) -> Dict[str, str]:
    return {t["Key"]: t["Value"] for t in instance.get("Tags") or []}


def vcpus_of(instance: dict) -> int:
    cpu = instance.get("CpuOptions") or {}
    return int(cpu.get("CoreCount", 1)) * int(cpu.get("ThreadsPerCore", 1))


def lifetime_hours(tags: Dict[str, str], default: int) -> int:
    value = tags.get("MaxLifetimeHours", "")
    return int(value) if value.isdigit() and int(value) > 0 else default


def record_key(prefix: str, project: str, run_id: str, task_id: str, event: str, day: datetime) -> str:
    """Where `task run` and `task sweep` put a run's record (jaws.run_records.key)."""
    run, task = (_KEY_PART.sub("-", part) for part in (run_id, task_id))
    return f"{prefix}/project={project}/date={day.strftime('%Y-%m-%d')}/{run}.{task}.{event}.json"


def describe(instance: dict, tags: Dict[str, str]) -> str:
    parts = [f"{instance['InstanceId']} ({instance.get('InstanceType', '?')})"]
    for key in ("Name", "Project", "Purpose", "RunId", "TaskId"):
        if tags.get(key):
            parts.append(f"{key}={tags[key]}")
    return ", ".join(parts)


# ------------------------------------------------------------------ the sweep
def expired(instances: Iterable[dict], now: datetime, purpose: str, default_max_hours: int,
            setup_hours: int) -> List[Tuple[dict, float, int]]:
    """The task instances past their lifetime plus setup: (instance, age in
    hours, the lifetime it was held to)."""
    found = []
    for instance in instances:
        tags = tags_of(instance)
        if tags.get("Purpose") != purpose or instance["State"]["Name"] not in SWEEPABLE_STATES:
            continue
        hours = lifetime_hours(tags, default_max_hours)
        age = now - instance["LaunchTime"]
        if age > timedelta(hours=hours + setup_hours):
            found.append((instance, age.total_seconds() / 3600, hours))
    return found


def swept_record(instance: dict, reason: str, at: datetime) -> Optional[dict]:
    """The `swept` record jaws.tasks.swept_record writes, or None for an
    instance without the RunId and TaskId tags that name its run."""
    tags = tags_of(instance)
    if not (tags.get("RunId") and tags.get("TaskId") and tags.get("Project")):
        return None
    attributes = {
        "profile": tags.get("Profile", "cpu"),
        "lifecycle": tags.get("Lifecycle"),
        "launched_at": timestamp(instance["LaunchTime"]),
        "max_hours": tags.get("MaxLifetimeHours"),
        "swept_by": "guardrails",
    }
    return {
        "schema": SCHEMA,
        "event": "swept",
        "at": timestamp(at),
        "tags": tags,
        "project": tags["Project"],
        "campaign": tags.get("Campaign"),
        "kind": tags.get("Workflow"),
        "instance": {"type": instance.get("InstanceType"), "market": tags.get("Lifecycle"), "id": instance["InstanceId"]},
        "reason": reason,
        "attributes": {k: v for k, v in attributes.items() if v is not None},
    }


# ------------------------------------------------------------ unaccounted
def matches(tags: Dict[str, str], accounted_tags: Dict[str, List[str]]) -> bool:
    return bool(accounted_tags) and all(tags.get(key) in values for key, values in accounted_tags.items())


def unaccounted(instances: Iterable[dict], now: datetime, purpose: str, accounted_tags: Dict[str, List[str]],
                grace_minutes: int, has_started: Callable[[str, str, str, datetime], bool]) -> Dict[str, dict]:
    """The live instances no Jaws stack or `task run` started, as problems by key."""
    problems: Dict[str, dict] = {}
    for instance in instances:
        if instance["State"]["Name"] not in LIVE_STATES:
            continue
        if now - instance["LaunchTime"] < timedelta(minutes=grace_minutes):
            continue
        tags = tags_of(instance)
        if tags.get("Purpose") == purpose:
            project, run_id, task_id = tags.get("Project"), tags.get("RunId"), tags.get("TaskId")
            if project and run_id and task_id and has_started(project, run_id, task_id, instance["LaunchTime"]):
                continue
            why = ("a task instance with no `started` record for its run: it was not launched by `task run`"
                   if project and run_id and task_id else
                   "a task instance without the Project, RunId and TaskId tags `task run` sets")
        elif matches(tags, accounted_tags):
            continue
        else:
            why = "it does not carry the tags of an instance a Jaws stack builds"
        problems[f"unaccounted:{instance['InstanceId']}"] = {
            "severity": "critical",
            "title": "Unaccounted instance",
            "detail": f"{describe(instance, tags)}, launched {timestamp(instance['LaunchTime'])}: {why}.",
        }
    return problems


# -------------------------------------------------------- sustained vCPUs
def sustained(instances: Iterable[dict], now: datetime, vcpus: int, hours: float,
              above_since: Optional[str]) -> Tuple[Dict[str, dict], Optional[str], int]:
    """The sustained-vCPU problem, if any; since when the level has been passed
    (None below it); and the running vCPUs."""
    running = sum(vcpus_of(i) for i in instances if i["State"]["Name"] in LIVE_STATES)
    if running <= vcpus:
        return {}, None, running
    since = above_since or _iso(now)
    if now - datetime.fromisoformat(since) < timedelta(hours=hours):
        return {}, since, running
    return {"sustained-vcpus": {
        "severity": "critical",
        "title": "Sustained vCPUs",
        "detail": f"{running} vCPUs running, over {vcpus}, continuously since {since[:16]}Z: longer than {hours:g} h.",
    }}, since, running


# ------------------------------------------------------------------ notify
def notify(state: dict, problems: Dict[str, dict], now: datetime, repeat_hours: int = REPEAT_HOURS) -> Tuple[List[str], dict]:
    """The messages to post for the problems, and their new state."""
    old = state.get("problems") or {}
    messages, new = [], {}
    for key, p in sorted(problems.items()):
        prev = old.get(key)
        due = prev is None or now - datetime.fromisoformat(prev["posted"]) >= timedelta(hours=repeat_hours)
        if due:
            messages.append(f"🚨 [FIRING] {p['title']} — severity: {p['severity']}\n{p['detail']}")
        new[key] = {**p, "since": prev["since"] if prev else _iso(now), "posted": _iso(now) if due else prev["posted"]}
    for key, prev in sorted(old.items()):
        if key not in problems:
            messages.append(f"✅ [RESOLVED] {prev['title']}\n{prev['detail']}")
    return messages, {"problems": new}


# --------------------------------------------------------------------- I/O
def post_json(url: str, text: str) -> None:
    body = json.dumps({"text": text}).encode()
    request = urllib.request.Request(url, data=body, method="POST", headers={"Content-Type": "application/json"})
    with urllib.request.urlopen(request, timeout=10) as response:
        if response.status >= 300:
            raise OSError(f"Slack answered {response.status}")


def default_clients() -> Dict[str, Any]:
    import boto3  # the Lambda runtime has it; the unit tests never need it

    return {"ec2": boto3.client("ec2"), "s3": boto3.client("s3"), "ssm": boto3.client("ssm"),
            "post": post_json, "now": lambda: datetime.now(timezone.utc)}


def list_instances(ec2) -> List[dict]:
    found = []
    pages = ec2.get_paginator("describe_instances").paginate(
        Filters=[{"Name": "instance-state-name", "Values": list(SWEEPABLE_STATES)}])
    for page in pages:
        for reservation in page["Reservations"]:
            found.extend(reservation["Instances"])
    return found


def _load_state(ssm, name: str) -> dict:
    try:
        state = json.loads(ssm.get_parameter(Name=name)["Parameter"]["Value"])
        return state if isinstance(state, dict) else {}
    except Exception:  # missing or unreadable state starts fresh
        return {}


def _missing(error: Exception) -> bool:
    code = getattr(error, "response", {}).get("Error", {}).get("Code", "")
    return code in ("404", "NoSuchKey", "NotFound", "403", "AccessDenied")


def started_lookup(s3, bucket: str, prefix: str) -> Callable[[str, str, str, datetime], bool]:
    """Whether a run's `started` record exists. It is dated by the moment it was
    written, seconds after the launch, so the launch day and the next are tried."""
    def has_started(project: str, run_id: str, task_id: str, launched: datetime) -> bool:
        day = launched.astimezone(timezone.utc)
        for candidate in (day, day + timedelta(days=1)):
            try:
                s3.head_object(Bucket=bucket, Key=record_key(prefix, project, run_id, task_id, "started", candidate))
                return True
            except Exception as error:
                if not _missing(error):
                    raise
        return False
    return has_started


def write_record(s3, bucket: str, prefix: str, record: dict) -> None:
    """Put the record once; one that is already there is left as it is."""
    key = record_key(prefix, record["project"], record["tags"]["RunId"], record["tags"]["TaskId"], record["event"],
                     datetime.fromisoformat(record["at"].replace("Z", "+00:00")))
    try:
        s3.put_object(Bucket=bucket, Key=key, Body=json.dumps(record, sort_keys=True).encode(),
                      ContentType="application/json", IfNoneMatch="*")
    except Exception as error:
        code = getattr(error, "response", {}).get("Error", {}).get("Code", "")
        if code not in ("PreconditionFailed", "412"):
            raise


def handler(event, context, clients: Optional[Dict[str, Any]] = None) -> dict:
    """One run of every check that is on."""
    clients = clients or default_clients()
    env = os.environ
    config = json.loads(env["CONFIG"])
    now: datetime = clients["now"]()
    purpose = config.get("task_purpose", "ci-task")
    records = config.get("records")
    ec2, s3, ssm = clients["ec2"], clients["s3"], clients["ssm"]

    state = _load_state(ssm, env["STATE_PARAMETER"])
    instances = list_instances(ec2)
    posts: List[Tuple[str, str]] = []
    errors: List[str] = []

    swept_ids = set()
    sweep = config.get("sweep")
    if sweep:
        for instance, age, hours in expired(instances, now, purpose, sweep["default_max_hours"], sweep["setup_hours"]):
            tags = tags_of(instance)
            reason = (f"past its lifetime: {age:.1f} h since launch, over MaxLifetimeHours {hours} "
                      f"plus {sweep['setup_hours']} h of setup")
            ec2.terminate_instances(InstanceIds=[instance["InstanceId"]])
            swept_ids.add(instance["InstanceId"])
            note = ""
            record = swept_record(instance, reason, now)
            if record is None:
                note = "\nNo run record: it has no Project, RunId and TaskId tags to name its run."
            elif records:
                try:
                    write_record(s3, records["bucket"], records["prefix"], record)
                except Exception as error:  # the instance is terminated either way
                    errors.append(f"the swept record of {instance['InstanceId']}: {error}")
                    note = "\nIts swept record was not written; see the guard's log."
            posts.append(("pipeline", f"🧹 [SWEPT] Task instance terminated\n{describe(instance, tags)}: {reason}.{note}"))

    live = [i for i in instances if i["InstanceId"] not in swept_ids]
    problems: Dict[str, dict] = {}
    check = config.get("unaccounted")
    if check and records:
        has_started = started_lookup(s3, records["bucket"], records["prefix"])
        problems.update(unaccounted(live, now, purpose, check["accounted_tags"], check["grace_minutes"], has_started))

    vcpus = config.get("sustained_vcpus")
    above_since = None
    if vcpus:
        found, above_since, _ = sustained(live, now, vcpus["vcpus"], vcpus["hours"], state.get("vcpus_above_since"))
        problems.update(found)

    messages, new_state = notify(state, problems, now)
    new_state["vcpus_above_since"] = above_since
    posts.extend(("host", m) for m in messages)

    if posts and config.get("webhooks"):
        webhooks = config["webhooks"]
        cache: Dict[str, str] = {}
        for route, text in posts:
            parameter = webhooks.get(route) or webhooks["host"]
            if parameter not in cache:
                cache[parameter] = ssm.get_parameter(Name=parameter, WithDecryption=True)["Parameter"]["Value"]
            clients["post"](cache[parameter], text)
    ssm.put_parameter(Name=env["STATE_PARAMETER"], Value=json.dumps(new_state), Type="String", Overwrite=True)
    if errors:
        raise RuntimeError("; ".join(errors))
    return {"swept": sorted(swept_ids), "problems": sorted(problems), "posted": len(posts) if config.get("webhooks") else 0}
