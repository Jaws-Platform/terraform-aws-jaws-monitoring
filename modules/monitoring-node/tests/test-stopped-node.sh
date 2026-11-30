#!/usr/bin/env bash
#
# A stopped instance has released its public IP, and the AWS provider reads
# associate_public_ip_address back from that: false, against the true the node
# is launched with, which forces replacement. So a plan made in the node's
# off-hours would replace it. Mocked providers read nothing back, so
# `terraform test` can't show that plan; this holds the instance to ignoring
# the read-back instead.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
main="$here/../main.tf"

instance="$(awk '/^resource "aws_instance" "this" \{$/ {found = 1} found {print} found && /^\}$/ {exit}' "$main")"
if [[ -z $instance ]]; then
  echo "FAIL: main.tf has no aws_instance.this" >&2
  exit 1
fi

if ! grep -Eq '^  associate_public_ip_address += true$' <<< "$instance"; then
  echo "FAIL: the node is no longer launched with associate_public_ip_address = true, which this test and the ignore are for" >&2
  exit 1
fi

lifecycle="$(awk '/^  lifecycle \{$/ {found = 1} found {print} found && /^  \}$/ {exit}' <<< "$instance")"
ignored="$(tr '\n' ' ' <<< "$lifecycle" | sed -nE 's/.*ignore_changes *= *\[([^]]*)\].*/\1/p')"
if ! grep -Eq '(^|[ ,])associate_public_ip_address([ ,]|$)' <<< "$ignored"; then
  echo "FAIL: aws_instance.this does not ignore associate_public_ip_address, so a plan made while the node is stopped replaces it" >&2
  exit 1
fi

echo "PASS: a stopped node's public IP read-back is ignored"
