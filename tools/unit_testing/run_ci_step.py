"""Runs one step of CI's unit test job, so that the image has the same recoil-lua and Lux as CI."""

import os
import subprocess
import sys

import yaml

with open("/ci/test_unit.yml") as workflow:
    job = yaml.safe_load(workflow)["jobs"]["busted"]
commands = {step["name"]: step.get("run") for step in job["steps"] if "name" in step}
subprocess.run(["bash", "-e", "-c", commands[sys.argv[1]]], env={**os.environ, **job["env"]}, check=True)
