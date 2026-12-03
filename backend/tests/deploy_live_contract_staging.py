"""Reviewed, scoped live-contract image update for the isolated LINKX test host.

No production target, credentials, migrations or room-changing operations exist
in this script. Default is read-only preflight. --apply explicitly builds and
recreates only test php-backend; tool-policy denial must never be worked around.
Stage canonical backend paths plus Dockerfile.live-contract-patch, the existing
deploy_call_state_staging.py helper, and manifest.json (relative path -> SHA256).
"""
import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import tempfile
import traceback

from deploy_call_state_staging import command, inspect, compose_with_current_environment, PHP, WORKER, STACK

BASE = "linkx-test-php:group-actor-cache-20261020"
PATCH = (
    "route/app.php", "app/controller/LiveController.php",
    "app/service/LiveInteractionService.php", "app/service/RealtimeEventService.php",
    "app/service/TencentRtcService.php", "app/service/I18nService.php",
)
CHECK = "tests/verify_live_runtime_contract.php"
DOCKERFILE = "Dockerfile.live-contract-patch"
PRESERVE = (
    "app/controller/CallController.php", "app/service/CallStateService.php",
    "app/command/ExpireCalls.php", "config/console.php", "docker/call-expiry-scheduler.sh",
    "app/service/OpenImService.php", "OpenImSdk/src/Core/Utils.php",
    "app/controller/PushController.php", "app/service/PushDeviceService.php",
    "app/service/AndroidPushService.php", "app/service/AuthSessionService.php",
    "app/service/MeetingPermissionApplyService.php", "app/middleware/JwtAuth.php",
    "config/tencent_rtc.php", "config/tencent_live.php", "config/database.php",
)
COMPOSE_FILES = (
    "compose.prod.yml", "compose.live-test.yml", "compose.call-state-test.yml",
    "compose.group-token-test.yml", "compose.android-push-test.yml",
)


def environment(container):
    return dict(entry.split("=", 1) for entry in container["Config"]["Env"])


def topology(container):
    return (sorted((m["Type"], m["Source"], m["Destination"], m["RW"]) for m in container["Mounts"]),
            sorted(container["NetworkSettings"]["Networks"]), container["HostConfig"].get("PortBindings"),
            container["HostConfig"].get("RestartPolicy"))


def source_hashes(prefix, paths):
    output = command(prefix + ["sha256sum"] + ["/var/www/html/" + path for path in paths])
    return {line.split(None, 1)[1].removeprefix("/var/www/html/"): line.split(None, 1)[0]
            for line in output.splitlines()}


def semantic_lines(source, exclude):
    return [line.strip() for line in source.splitlines()
            if line.strip() and not line.lstrip().startswith("//") and exclude not in line]


def schema_and_active_streams():
    # SELECT/SHOW only. Never call LiveInteractionService: it changes expired rows.
    php = r'''require "/var/www/html/vendor/autoload.php";
$app=new \think\App("/var/www/html/"); $app->initialize(); $out=[];
foreach(["live_streams","live_cohosts"] as $table) {
  $out["columns"][$table]=array_column(\think\facade\Db::query("SHOW COLUMNS FROM ".$table),"Field");
}
$out["active"]=\think\facade\Db::table("live_streams")->whereIn("status",["starting","live"])
  ->field("stream_id,status,host_last_seen_at")->order("id")->select()->toArray();
echo json_encode($out);'''
    data = json.loads(command(["docker", "exec", PHP, "php", "-r", php]))
    expected = {"live_streams": {"host_last_seen_at", "screen_presenter_id"},
                "live_cohosts": {"status", "reviewed_at", "screen_status", "screen_requested_at", "last_seen_at", "left_at"}}
    if any(not columns.issubset(data["columns"].get(table, [])) for table, columns in expected.items()):
        raise RuntimeError("Live schema is incomplete; this script will not run migrations")
    return data["active"]


def check_active_streams(rows, acknowledged):
    unexpected = sorted({row["stream_id"] for row in rows} - set(acknowledged))
    if unexpected:
        print(json.dumps({"unacknowledgedActiveStreamIds": unexpected}), flush=True)
        raise RuntimeError("Existing live rooms require explicit expiry-impact review")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--stage", required=True)
    parser.add_argument("--image", required=True)
    parser.add_argument("--ack-active-stream", action="append", default=[])
    parser.add_argument("--apply", action="store_true")
    args = parser.parse_args()
    stage = Path(args.stage).resolve(strict=True)
    if os.geteuid() != 0 or stage.parent != Path("/tmp") or not stage.name.startswith("linkx-live-contract-"):
        raise RuntimeError("Unexpected test staging context")
    if not re.fullmatch(r"linkx-test-php:live-contract-[a-z0-9-]+", args.image):
        raise RuntimeError("Unexpected candidate image")
    if any(not re.fullmatch(r"live_[a-f0-9]{20}", value) for value in args.ack_active_stream):
        raise RuntimeError("Expected exact reviewed stream IDs")
    if not Path("/etc/nginx/sites-enabled/test.linkx.buzz.conf").is_file() or "172.31.46.63" not in command(["hostname", "-I"]).split():
        raise RuntimeError("Not the authorized test host")
    manifest_path = stage / "manifest.json"
    if manifest_path.is_symlink():
        raise RuntimeError("Symlinked manifest")
    expected = json.loads(manifest_path.read_text(encoding="utf-8-sig"))
    if set(expected) != set(PATCH + (CHECK, DOCKERFILE)):
        raise RuntimeError("Unexpected patch manifest scope")
    for relative, digest in expected.items():
        source = stage / relative
        if not re.fullmatch(r"[a-f0-9]{64}", digest) or source.is_symlink() or stage not in source.resolve(strict=True).parents or not source.is_file() or hashlib.sha256(source.read_bytes()).hexdigest() != digest:
            raise RuntimeError("Patch identity or containment mismatch")
    current, worker = inspect(PHP), inspect(WORKER)
    if current["Config"]["Image"] != BASE or not current["State"]["Running"] or not worker["State"]["Running"]:
        raise RuntimeError("Expected test image/worker is not running")
    if json.loads(command(["docker", "image", "inspect", BASE]))[0]["Id"] != current["Image"]:
        raise RuntimeError("Base image tag no longer identifies the running image")
    labels = current["Config"]["Labels"]
    config_files = [str(STACK / item) for item in COMPOSE_FILES]
    if labels.get("com.docker.compose.project") != "imstack" or labels.get("com.docker.compose.project.working_dir") != str(STACK) or labels.get("com.docker.compose.project.config_files", "").split(",") != config_files:
        raise RuntimeError("Existing Compose scope differs from reviewed test overlays")
    before_env = environment(current)
    if before_env.get("DATABASE_HOSTNAME") != "mysql-php" or before_env.get("DATABASE_DATABASE") != "openim" or before_env.get("REDIS_HOST") != "redis" or before_env.get("REDIS_SELECT", "0") != "0" or before_env.get("ANDROID_PUSH_WS_URL") != "wss://test.linkx.buzz/android-push/ws":
        raise RuntimeError("Test storage or push routing identity changed")
    for relative, exclude in [("route/app.php", "front/api/live/"), ("app/service/I18nService.php", "'live.")]:
        deployed = command(["docker", "exec", PHP, "cat", "/var/www/html/" + relative])
        if semantic_lines(deployed, exclude) != semantic_lines((stage / relative).read_text(encoding="utf-8-sig"), exclude):
            raise RuntimeError("Patch modifies unrelated routes or translations")
    preserved = source_hashes(["docker", "exec", PHP], PRESERVE)
    names = command(["docker", "ps", "--filter", "label=com.docker.compose.project=imstack", "--format", "{{.Names}}"])
    others = {name: inspect(name)["Id"] for name in names.splitlines() if name != PHP}
    others[WORKER] = worker["Id"]
    active = schema_and_active_streams()
    check_active_streams(active, args.ack_active_stream)
    override = STACK / "compose.live-contract-test.yml"
    if override.exists() or override.is_symlink():
        raise RuntimeError("Live contract override already exists; review instead of replacing")
    print(json.dumps({"result": "PRECHECK_PASSED", "apply": args.apply, "scope": "test-php-backend-only",
                      "baseImage": BASE, "candidateImage": args.image, "patchHashes": expected,
                      "acknowledgedActiveStreams": active, "nonliveRoutesAndTranslations": "unchanged",
                      "preservedFileCount": len(preserved), "otherContainers": len(others),
                      "migration": "not-needed-and-not-performed"}), flush=True)
    if not args.apply:
        return
    command(["docker", "build", "--build-arg", "BASE_IMAGE=" + BASE, "-f", str(stage / DOCKERFILE), "-t", args.image, str(stage)])
    candidate = ["docker", "run", "--rm", "--network", "none", "--entrypoint"]
    check = json.loads(command(candidate + ["php", args.image, CHECK]))
    if check.get("status") != "PASS":
        raise RuntimeError("Candidate runtime contract failed")
    candidate_preserved = command(candidate + ["sha256sum", args.image] + ["/var/www/html/" + path for path in PRESERVE])
    candidate_hashes = {line.split(None, 1)[1].removeprefix("/var/www/html/"): line.split(None, 1)[0] for line in candidate_preserved.splitlines()}
    if candidate_hashes != preserved:
        raise RuntimeError("Candidate changed unrelated call/group/push source")
    compose = ["docker", "compose", "-p", "imstack"]
    for path in config_files:
        compose += ["-f", path]
    # Temporary environment contains the existing test values only, remains
    # root-private and is deleted by context exit. It is never printed.
    with tempfile.TemporaryDirectory(prefix="linkx-live-contract-env-", dir="/tmp") as directory:
        prepared = compose_with_current_environment(compose, current, Path(directory) / "compose.env")
        candidate_override = stage / "compose.live-contract-test.yml"
        candidate_override.write_text("services:\n  php-backend:\n    image: " + args.image + "\n", encoding="utf-8")
        rendered = json.loads(command(prepared + ["-f", str(candidate_override), "config", "--format", "json"], cwd=STACK))["services"]["php-backend"]
        image = json.loads(command(["docker", "image", "inspect", args.image]))[0]
        predicted = dict(entry.split("=", 1) for entry in image["Config"].get("Env", []))
        predicted.update({key: str(value or "") for key, value in rendered.get("environment", {}).items()})
        if predicted != before_env or rendered["image"] != args.image:
            raise RuntimeError("Candidate changes runtime environment")
        check_active_streams(schema_and_active_streams(), args.ack_active_stream)
        if inspect(PHP)["Id"] != current["Id"]:
            raise RuntimeError("Test backend changed during preparation")
        command(["rsync", "--checksum", "--dirs", "--delete", str(candidate_override), str(override)])
        command(prepared + ["-f", str(override), "up", "-d", "--no-deps", "php-backend"], cwd=STACK)
    deployed = inspect(PHP)
    if not deployed["State"]["Running"] or deployed["Config"]["Image"] != args.image or environment(deployed) != before_env or topology(deployed) != topology(current):
        raise RuntimeError("Deployed runtime differs from reviewed candidate")
    if source_hashes(["docker", "exec", PHP], PATCH + (CHECK,)) != {path: expected[path] for path in PATCH + (CHECK,)}:
        raise RuntimeError("Deployed live patch hash mismatch")
    if source_hashes(["docker", "exec", PHP], PRESERVE) != preserved:
        raise RuntimeError("Deployed unrelated files changed")
    if any(inspect(name)["Id"] != identity or not inspect(name)["State"]["Running"] for name, identity in others.items()):
        raise RuntimeError("Existing worker or unrelated test service changed")
    contract = json.loads(command(["docker", "exec", PHP, "php", CHECK]))
    if contract.get("status") != "PASS":
        raise RuntimeError("Deployed runtime contract failed")
    for relative in PATCH:
        target = STACK / "openim-php-backend" / relative
        if target.is_symlink() or (STACK / "openim-php-backend") not in target.resolve().parents:
            raise RuntimeError("Unexpected host source target")
        command(["rsync", "--checksum", "--dirs", "--delete", str(stage / relative), str(target)])
    print(json.dumps({"result": "DEPLOYED_TEST_ONLY", "image": args.image, "contract": "PASS",
                      "sourceHashesVerified": len(PATCH), "unrelatedFilesPreserved": len(preserved),
                      "environmentUnchanged": True, "topologyUnchanged": True,
                      "otherContainerIdsUnchanged": len(others), "migrationPerformed": False,
                      "roomMutationPerformedByScript": False}), flush=True)


if __name__ == "__main__":
    try:
        main()
    except Exception as error:
        # Subprocess stderr and environment may contain credentials.
        print(json.dumps({"result": "FAILED", "errorClass": type(error).__name__,
                          "locations": [{"file": Path(frame.filename).name, "line": frame.lineno}
                                        for frame in traceback.extract_tb(error.__traceback__)]}), flush=True)
        raise SystemExit(1)
