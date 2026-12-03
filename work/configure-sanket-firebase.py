"""Run the existing Sanket VM updater with Firebase settings for sanket-api."""

import argparse
import importlib.util
import sys
from copy import deepcopy
from pathlib import Path


TARGET = "/run/secrets/firebase-service-account.json"
PROJECT = "marktnotificationsystem"


def configured_container(original, key_file):
    config = deepcopy(original)
    variables = {
        "FIREBASE_PROJECT_ID": PROJECT,
        "FIREBASE_CREDENTIALS_FILE": TARGET if key_file else "",
    }
    env = config["Config"].get("Env") or []
    config["Config"]["Env"] = [
        entry for entry in env if entry.partition("=")[0] not in variables
    ] + [f"{name}={value}" for name, value in variables.items()]

    if key_file:
        source = str(key_file)
        mounts = config.setdefault("Mounts", [])
        existing = next((mount for mount in mounts if mount["Destination"] == TARGET), None)
        if existing and (
            existing["Type"] != "bind" or existing["Source"] != source or existing["RW"]
        ):
            raise ValueError(f"The API already has a different mount at {TARGET}.")
        if existing is None:
            host = config["HostConfig"]
            host["Mounts"] = [
                *(host.get("Mounts") or []),
                {"Type": "bind", "Source": source, "Target": TARGET, "ReadOnly": True},
            ]
            mounts.append(
                {"Type": "bind", "Source": source, "Destination": TARGET, "RW": False}
            )
    return config


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("updater", type=Path)
    parser.add_argument("repo", type=Path)
    parser.add_argument("--key-file", type=Path, help="Optional host path to the service-account JSON")
    args = parser.parse_args()

    updater = args.updater.resolve()
    repo = args.repo.resolve()
    if not updater.is_file():
        parser.error(f"VM updater not found: {updater}")
    if not (repo / "backend" / "Dockerfile").is_file():
        parser.error(f"Sanket checkout not found: {repo}")
    key_file = args.key_file.resolve() if args.key_file else None
    if key_file and not key_file.is_file():
        parser.error(f"Service-account JSON not found: {key_file}")

    spec = importlib.util.spec_from_file_location("sanket_vm_updater", updater)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    stage = module.stage_container

    def stage_with_firebase(version, item):
        if item["name"] != "sanket-api":
            return stage(version, item)
        original = item["original"]
        try:
            item["original"] = configured_container(original, key_file)
        except ValueError as error:
            raise module.RolloutError(str(error)) from error
        try:
            return stage(version, item)
        finally:
            item["original"] = original

    module.stage_container = stage_with_firebase
    sys.argv = [str(updater), str(repo)]
    return module.main()


if __name__ == "__main__":
    sys.exit(main())
