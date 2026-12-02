"""Tests for the guardrails' guard Lambda (files/guard/guard.py), with fake AWS
clients and a fixed clock. Run with `python3 -m unittest discover -s files`."""

import json
import os
import sys
import unittest
from datetime import datetime, timedelta, timezone
from pathlib import Path
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parent / "guard"))
import guard  # noqa: E402

NOW = datetime(2026, 12, 3, 12, 0, tzinfo=timezone.utc)
PREFIX = "raw/provider=jaws/source=task-runs"
ACCOUNTED = {"ManagedBy": ["JAWS"], "Project": ["monitoring", "chess-bot"]}


def instance(iid, launched_hours_ago, tags=None, state="running", cores=2, threads=2, itype="c8a.xlarge"):
    return {
        "InstanceId": iid,
        "InstanceType": itype,
        "State": {"Name": state},
        "LaunchTime": NOW - timedelta(hours=launched_hours_ago),
        "CpuOptions": {"CoreCount": cores, "ThreadsPerCore": threads},
        "Tags": [{"Key": k, "Value": v} for k, v in (tags or {}).items()],
    }


def task(iid, hours_ago, max_hours="2", run="111-1", task_id="test", project="chess-bot"):
    tags = {"ManagedBy": "JAWS", "Project": project, "Purpose": "ci-task", "RunId": run, "TaskId": task_id,
            "Workflow": "ci", "Lifecycle": "spot", "Profile": "cpu"}
    if max_hours is not None:
        tags["MaxLifetimeHours"] = max_hours
    return instance(iid, hours_ago, tags)


class ClientError(Exception):
    def __init__(self, code):
        super().__init__(code)
        self.response = {"Error": {"Code": code}}


class FakeEc2:
    def __init__(self, instances):
        self.instances = instances
        self.terminated = []

    def get_paginator(self, name):
        assert name == "describe_instances"
        outer = self

        class Paginator:
            def paginate(self, Filters):
                states = Filters[0]["Values"]
                yield {"Reservations": [{"Instances": [i for i in outer.instances if i["State"]["Name"] in states]}]}
        return Paginator()

    def terminate_instances(self, InstanceIds):
        self.terminated.extend(InstanceIds)


class FakeS3:
    def __init__(self, keys=()):
        self.keys = set(keys)
        self.puts = {}

    def head_object(self, Bucket, Key):
        if Key not in self.keys:
            raise ClientError("404")
        return {}

    def put_object(self, Bucket, Key, Body, ContentType, IfNoneMatch):
        if Key in self.keys:
            raise ClientError("PreconditionFailed")
        self.keys.add(Key)
        self.puts[Key] = json.loads(Body)


class FakeSsm:
    def __init__(self, state=None):
        self.values = {"/hooks/platform": "https://hooks.example/platform", "/hooks/runs": "https://hooks.example/runs"}
        if state is not None:
            self.values["/acme/guardrails-state"] = json.dumps(state)

    def get_parameter(self, Name, WithDecryption=False):
        if Name not in self.values:
            raise ClientError("ParameterNotFound")
        return {"Parameter": {"Value": self.values[Name]}}

    def put_parameter(self, Name, Value, Type, Overwrite):
        self.values[Name] = Value

    def state(self):
        return json.loads(self.values["/acme/guardrails-state"])


CONFIG = {
    "task_purpose": "ci-task",
    "records": {"bucket": "acme-billing", "prefix": PREFIX},
    "webhooks": {"host": "/hooks/platform", "pipeline": "/hooks/runs"},
    "sweep": {"default_max_hours": 6, "setup_hours": 1},
    "unaccounted": {"accounted_tags": ACCOUNTED, "grace_minutes": 5},
    "sustained_vcpus": {"vcpus": 16, "hours": 8},
}


def started_key(project, run, task_id, day):
    return guard.record_key(PREFIX, project, run, task_id, "started", day)


def run(instances, s3=None, ssm=None, config=None, now=NOW):
    ec2, s3, ssm, posts = FakeEc2(instances), s3 or FakeS3(), ssm or FakeSsm(), []
    clients = {"ec2": ec2, "s3": s3, "ssm": ssm, "post": lambda url, text: posts.append((url, text)), "now": lambda: now}
    env = {"CONFIG": json.dumps(config or CONFIG), "STATE_PARAMETER": "/acme/guardrails-state"}
    with mock.patch.dict(os.environ, env, clear=True):
        result = guard.handler({}, None, clients)
    return result, ec2, s3, ssm, posts


class SweepTest(unittest.TestCase):
    def test_terminates_past_lifetime_plus_setup(self):
        old, young = task("i-old", 3.5, max_hours="2"), task("i-young", 2.5, max_hours="2", run="222-1")
        s3 = FakeS3({started_key("chess-bot", "111-1", "test", NOW - timedelta(hours=3.5)),
                     started_key("chess-bot", "222-1", "test", NOW - timedelta(hours=2.5))})
        result, ec2, s3, _, posts = run([old, young], s3=s3)
        self.assertEqual(ec2.terminated, ["i-old"])
        self.assertEqual(result["swept"], ["i-old"])
        self.assertEqual(len(s3.puts), 1)
        record = next(iter(s3.puts.values()))
        self.assertEqual((record["schema"], record["event"], record["project"]), ("runs-1", "swept", "chess-bot"))
        self.assertEqual((record["tags"]["RunId"], record["tags"]["TaskId"]), ("111-1", "test"))
        self.assertTrue(next(iter(s3.puts)).endswith("/project=chess-bot/date=2026-12-03/111-1.test.swept.json"))
        self.assertIn("MaxLifetimeHours 2 plus 1 h", record["reason"])
        self.assertTrue(all(isinstance(v, str) for v in record["attributes"].values()))
        self.assertEqual([(url, text.splitlines()[0]) for url, text in posts],
                         [("https://hooks.example/runs", "🧹 [SWEPT] Task instance terminated")])

    def test_an_instance_without_a_lifetime_is_held_to_the_default(self):
        result, ec2, *_ = run([task("i-a", 6.5, max_hours=None), task("i-b", 7.5, max_hours=None, run="2")])
        self.assertEqual(ec2.terminated, ["i-b"])

    def test_a_bad_lifetime_is_held_to_the_default(self):
        self.assertEqual(guard.lifetime_hours({"MaxLifetimeHours": "9999x"}, 6), 6)
        self.assertEqual(guard.lifetime_hours({"MaxLifetimeHours": "0"}, 6), 6)
        self.assertEqual(guard.lifetime_hours({"MaxLifetimeHours": "3"}, 6), 3)

    def test_stopped_task_instances_are_swept_too(self):
        stopped = task("i-s", 9, max_hours="2")
        stopped["State"]["Name"] = "stopped"
        _, ec2, *_ = run([stopped])
        self.assertEqual(ec2.terminated, ["i-s"])

    def test_never_touches_an_instance_that_is_not_a_task(self):
        node = instance("i-node", 500, {"ManagedBy": "JAWS", "Project": "monitoring"})
        _, ec2, *_ = run([node])
        self.assertEqual(ec2.terminated, [])

    def test_an_instance_without_run_tags_is_swept_without_a_record(self):
        bare = instance("i-bare", 9, {"Purpose": "ci-task", "Project": "chess-bot"})
        _, ec2, s3, _, posts = run([bare])
        self.assertEqual(ec2.terminated, ["i-bare"])
        self.assertEqual(s3.puts, {})
        self.assertIn("No run record", posts[0][1])

    def test_an_existing_record_is_left_alone(self):
        old = task("i-old", 4)
        key = guard.record_key(PREFIX, "chess-bot", "111-1", "test", "swept", NOW)
        s3 = FakeS3({key, started_key("chess-bot", "111-1", "test", NOW - timedelta(hours=4))})
        _, ec2, s3, *_ = run([old], s3=s3)
        self.assertEqual(ec2.terminated, ["i-old"])
        self.assertEqual(s3.puts, {})

    def test_off_without_the_sweep_key(self):
        config = {k: v for k, v in CONFIG.items() if k not in ("sweep", "unaccounted")}
        _, ec2, *_ = run([task("i-old", 30)], config=config)
        self.assertEqual(ec2.terminated, [])


class UnaccountedTest(unittest.TestCase):
    def test_a_task_with_its_started_record_is_accounted(self):
        launched = NOW - timedelta(hours=1)
        s3 = FakeS3({started_key("chess-bot", "111-1", "test", launched)})
        result, *_ = run([task("i-t", 1)], s3=s3)
        self.assertEqual(result["problems"], [])

    def test_the_record_may_be_dated_the_day_after_the_launch(self):
        late = NOW.replace(hour=23, minute=59, second=58) - timedelta(days=1)
        t = task("i-t", 0)
        t["LaunchTime"] = late
        s3 = FakeS3({started_key("chess-bot", "111-1", "test", late + timedelta(seconds=5))})
        result, *_ = run([t], s3=s3)
        self.assertEqual(result["problems"], [])

    def test_a_task_launched_outside_task_run_is_critical(self):
        result, _, _, ssm, posts = run([task("i-rogue", 0.5)])
        self.assertEqual(result["problems"], ["unaccounted:i-rogue"])
        self.assertEqual(posts[0][0], "https://hooks.example/platform")
        self.assertTrue(posts[0][1].startswith("🚨 [FIRING] Unaccounted instance — severity: critical"))
        self.assertIn("no `started` record", posts[0][1])
        self.assertIn("unaccounted:i-rogue", ssm.state()["problems"])

    def test_a_task_is_given_a_grace_period(self):
        result, *_ = run([task("i-new", 3 / 60)])
        self.assertEqual(result["problems"], [])

    def test_stack_instances_are_accounted_by_their_tags(self):
        node = instance("i-node", 50, {"ManagedBy": "JAWS", "Project": "monitoring"})
        result, *_ = run([node])
        self.assertEqual(result["problems"], [])

    def test_an_untagged_or_foreign_instance_is_critical(self):
        stray = instance("i-stray", 1, {"Name": "miner"})
        foreign = instance("i-foreign", 1, {"ManagedBy": "JAWS", "Project": "not-ours"})
        result, *_ = run([stray, foreign])
        self.assertEqual(result["problems"], ["unaccounted:i-foreign", "unaccounted:i-stray"])

    def test_a_stopped_instance_is_not_judged(self):
        stray = instance("i-stray", 1, {"Name": "x"}, state="stopped")
        result, *_ = run([stray])
        self.assertEqual(result["problems"], [])

    def test_posts_once_repeats_and_resolves(self):
        stray = instance("i-stray", 1, {"Name": "x"})
        _, _, _, ssm, posts = run([stray])
        self.assertEqual(len(posts), 1)
        _, _, _, ssm, posts = run([stray], ssm=_carry(ssm), now=NOW + timedelta(minutes=5))
        self.assertEqual(posts, [])
        _, _, _, ssm, posts = run([stray], ssm=_carry(ssm), now=NOW + timedelta(hours=4))
        self.assertEqual(len(posts), 1)
        _, _, _, ssm, posts = run([], ssm=_carry(ssm), now=NOW + timedelta(hours=4, minutes=5))
        self.assertTrue(posts[0][1].startswith("✅ [RESOLVED] Unaccounted instance"))
        self.assertEqual(ssm.state()["problems"], {})

    def test_a_swept_instance_is_not_also_unaccounted(self):
        result, *_ = run([task("i-old", 30)])
        self.assertEqual(result["swept"], ["i-old"])
        self.assertEqual(result["problems"], [])


def _carry(ssm):
    fresh = FakeSsm()
    fresh.values.update(ssm.values)
    return fresh


class SustainedVcpusTest(unittest.TestCase):
    def big(self, iid="i-big"):
        return instance(iid, 1, {"ManagedBy": "JAWS", "Project": "chess-bot"}, cores=16, threads=2)  # 32 vCPUs

    def test_passing_the_level_briefly_is_quiet(self):
        result, _, _, ssm, posts = run([self.big()])
        self.assertEqual(result["problems"], [])
        self.assertEqual(ssm.state()["vcpus_above_since"], NOW.isoformat())

    def test_fires_after_the_duration_and_resolves(self):
        ssm = FakeSsm({"problems": {}, "vcpus_above_since": (NOW - timedelta(hours=8, minutes=1)).isoformat()})
        result, _, _, ssm, posts = run([self.big()], ssm=ssm)
        self.assertEqual(result["problems"], ["sustained-vcpus"])
        self.assertIn("32 vCPUs running, over 16", posts[0][1])
        _, _, _, ssm, posts = run([], ssm=_carry(ssm), now=NOW + timedelta(minutes=5))
        self.assertTrue(posts[0][1].startswith("✅ [RESOLVED] Sustained vCPUs"))
        self.assertIsNone(ssm.state()["vcpus_above_since"])

    def test_dropping_below_resets_the_clock(self):
        ssm = FakeSsm({"problems": {}, "vcpus_above_since": (NOW - timedelta(hours=7)).isoformat()})
        _, _, _, ssm, _ = run([instance("i-small", 1, {"ManagedBy": "JAWS", "Project": "chess-bot"})], ssm=ssm)
        self.assertIsNone(ssm.state()["vcpus_above_since"])


class PostingTest(unittest.TestCase):
    def test_without_slack_nothing_is_posted_but_the_sweep_runs(self):
        config = {k: v for k, v in CONFIG.items() if k != "webhooks"}
        result, ec2, _, _, posts = run([task("i-old", 30)], config=config)
        self.assertEqual(ec2.terminated, ["i-old"])
        self.assertEqual(posts, [])

    def test_a_route_without_a_channel_falls_back_to_host(self):
        config = {**CONFIG, "webhooks": {"host": "/hooks/platform"}}
        _, _, _, _, posts = run([task("i-old", 30)], config=config)
        self.assertEqual(posts[0][0], "https://hooks.example/platform")

    def test_a_failed_post_keeps_the_old_state(self):
        ec2, s3, ssm = FakeEc2([instance("i-stray", 1, {"Name": "x"})]), FakeS3(), FakeSsm()

        def failing(url, text):
            raise OSError("Slack is down")
        clients = {"ec2": ec2, "s3": s3, "ssm": ssm, "post": failing, "now": lambda: NOW}
        env = {"CONFIG": json.dumps(CONFIG), "STATE_PARAMETER": "/acme/guardrails-state"}
        with mock.patch.dict(os.environ, env, clear=True), self.assertRaises(OSError):
            guard.handler({}, None, clients)
        self.assertNotIn("/acme/guardrails-state", ssm.values)


class RecordKeyTest(unittest.TestCase):
    def test_matches_the_cli(self):
        # jaws.run_records.key: each part kept to one file name.
        self.assertEqual(
            guard.record_key(PREFIX, "chess-bot", "1 2/3", "a:b", "started", NOW),
            f"{PREFIX}/project=chess-bot/date=2026-12-03/1-2-3.a-b.started.json")


if __name__ == "__main__":
    unittest.main()
