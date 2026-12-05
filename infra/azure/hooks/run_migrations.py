"""azd postdeploy hook: run migrations + seed (Container Apps Job) and wait for the result.

Runs on Windows and Linux (azure.yaml starts it from pwsh / sh). Uses the Azure CLI
(`az login` locally, azure/login with OIDC in GitHub Actions). Values come from the azd
environment: AZURE_RESOURCE_GROUP, API_APP_NAME, MIGRATION_JOB_NAME. Optional MIGRATION_IMAGE:
an image that is not running yet (CI migrates BEFORE switching the API to it).

1. points the job at MIGRATION_IMAGE, or else at the image the API runs (azd has just deployed it),
2. starts an execution (`alembic upgrade head && python scripts/seed.py`),
3. polls until it finishes; a failed execution exits with 1 and so fails `azd deploy`.
"""

import json
import os
import shutil
import subprocess
import sys
import time

TIMEOUT_S = 15 * 60
POLL_S = 10


def az(*args: str) -> str:
    executable = shutil.which("az") or shutil.which("az.cmd")
    if executable is None:
        raise SystemExit("Azure CLI (az) not found")
    result = subprocess.run(  # noqa: S603 - fixed az arguments, values from the azd env
        [executable, *args, "--only-show-errors"],
        capture_output=True,
        text=True,
        encoding="utf-8",
        check=False,
    )
    if result.returncode != 0:
        raise SystemExit(f"az {' '.join(args[:3])} failed:\n{result.stderr.strip()}")
    return result.stdout.strip()


def env(name: str) -> str:
    value = os.environ.get(name, "")
    if not value:
        raise SystemExit(f"{name} is not set (run inside azd: `azd hooks run postdeploy --service worker`)")
    return value


def main() -> int:
    group = env("AZURE_RESOURCE_GROUP")
    job = env("MIGRATION_JOB_NAME")
    api = env("API_APP_NAME")

    image = os.environ.get("MIGRATION_IMAGE", "") or az(
        "containerapp", "show", "-g", group, "-n", api,
        "--query", "properties.template.containers[0].image", "-o", "tsv",
    )  # fmt: skip
    print(f"Migration job {job}: image {image}", flush=True)
    az("containerapp", "job", "update", "-g", group, "-n", job, "--image", image, "-o", "none")

    started = json.loads(az("containerapp", "job", "start", "-g", group, "-n", job, "-o", "json"))
    execution = started["name"]
    print(f"Started execution {execution}", flush=True)

    deadline = time.monotonic() + TIMEOUT_S
    status = "Unknown"
    while time.monotonic() < deadline:
        time.sleep(POLL_S)
        status = az(
            "containerapp", "job", "execution", "show", "-g", group, "-n", job,
            "--job-execution-name", execution, "--query", "properties.status", "-o", "tsv",
        )  # fmt: skip
        print(f"  status: {status}", flush=True)
        if status == "Succeeded":
            print("Migrations and seed finished.")
            return 0
        if status in ("Failed", "Stopped", "Degraded"):
            break
    print(
        f"Migration job {execution} ended with status {status}. Logs: Azure Portal -> {job} -> "
        "Execution history, or Log Analytics table ContainerAppConsoleLogs_CL.",
        file=sys.stderr,
    )
    return 1


if __name__ == "__main__":
    sys.exit(main())
