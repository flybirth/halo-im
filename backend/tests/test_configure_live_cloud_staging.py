"""Offline only: synthetic credentials, inert Docker/SSH and temporary files."""
import contextlib
import copy
import io
import json
import os
from pathlib import Path, PurePosixPath
import subprocess
import tempfile
import unittest
from unittest.mock import patch

import configure_live_cloud_staging as config


class LiveCloudConfigurationTests(unittest.TestCase):
    def credentials(self):
        return {"secret_id": "AKID" + "s" * 24, "secret_key": "k" * 32}

    def test_strict_credentials_accept_only_two_string_fields(self):
        payload = self.credentials()
        self.assertEqual(config.read_credentials(io.BytesIO(json.dumps(payload).encode())), payload)

    def test_invalid_input_is_rejected_without_echoing_values(self):
        samples = [b"not-json-synthetic-secret", b"[]", b"null", b"{}", b"x" * 8193,
                   b'{"secret_id":"x","secret_id":"y","secret_key":"z"}', b"\xff"]
        for change in [{"token": "private"}, {"secret_id": True}, {"secret_key": 12},
                       {"secret_key": "k" * 16 + "\nEVIL=value"}, {"secret_key": "${TOKEN}"},
                       {"secret_id": "AKID" + "x" * 65}, {"secret_key": "k" * 129}]:
            payload = self.credentials(); payload.update(change); samples.append(json.dumps(payload).encode())
        for raw in samples:
            with self.subTest(kind=raw[:1]), self.assertRaisesRegex(RuntimeError, "^Invalid stdin credential shape$"):
                config.read_credentials(io.BytesIO(raw))

    def test_default_precheck_never_reads_stdin_or_prepares_secret_files(self):
        input_stream = unittest.mock.Mock()
        with patch.object(config, "precheck", return_value={"others": {"safe": "id"}}), \
                patch.object(config, "apply_configuration") as apply, \
                patch.object(config.tempfile, "TemporaryDirectory") as temporary, \
                contextlib.redirect_stdout(io.StringIO()) as output:
            self.assertEqual(config.entrypoint([], input_stream), 0)
        input_stream.read.assert_not_called(); apply.assert_not_called(); temporary.assert_not_called()
        evidence = json.loads(output.getvalue())
        self.assertFalse(evidence["filesystemWrites"]); self.assertFalse(evidence["stdinRead"])

    def test_explicit_apply_uses_stdin_not_arguments_or_stdout(self):
        values = self.credentials()
        seen = {}
        def apply(state, image, credentials):
            seen.update(credentials)
            return {"result": "synthetic-applied"}
        with patch.object(config, "precheck", return_value={}), patch.object(config, "apply_configuration", side_effect=apply), \
                contextlib.redirect_stdout(io.StringIO()) as output:
            self.assertEqual(config.entrypoint(["--apply"], io.BytesIO(json.dumps(values).encode())), 0)
        self.assertEqual(seen, values)
        for value in values.values(): self.assertNotIn(value, output.getvalue())

    def test_argument_error_never_echoes_rejected_secret_argument(self):
        with contextlib.redirect_stdout(io.StringIO()) as output, contextlib.redirect_stderr(io.StringIO()) as errors:
            self.assertEqual(config.entrypoint(["--accidental-synthetic-private-value"]), 1)
        self.assertNotIn("accidental", output.getvalue() + errors.getvalue())

    def test_exception_and_subprocess_output_are_never_forwarded(self):
        failure = subprocess.CalledProcessError(1, ["synthetic-private-argv"], output="synthetic-secret", stderr="synthetic-key")
        with patch.object(config, "precheck", side_effect=failure), contextlib.redirect_stdout(io.StringIO()) as output:
            self.assertEqual(config.entrypoint([]), 1)
        evidence = json.loads(output.getvalue())
        self.assertEqual(evidence["errorClass"], "CalledProcessError")
        self.assertFalse(evidence["automaticRetry"])
        self.assertNotIn("synthetic", output.getvalue())

    def test_private_file_is_exclusive_and_private_at_creation(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "private.env"
            config.private_file(path, "SYNTHETIC=private\n")
            self.assertEqual(path.read_text(), "SYNTHETIC=private\n")
            if os.name != "nt": self.assertEqual(path.stat().st_mode & 0o777, 0o600)
            with self.assertRaises(FileExistsError): config.private_file(path, "must-not-overwrite")
            self.assertEqual(path.read_text(), "SYNTHETIC=private\n")

    def test_new_overlay_has_only_env_file_path_not_credentials(self):
        text = config.overlay_text(PurePosixPath("/tmp/private/file.env"))
        self.assertEqual(text, 'services:\n  php-backend:\n    env_file:\n      - "/tmp/private/file.env"\n')
        for forbidden in ["secret_id", "SECRET_KEY=", "environment:", "image:", "live-expiry"]:
            self.assertNotIn(forbidden, text)
        self.assertIn('\\n', config.overlay_text(Path('/tmp/synthetic\nextra: bad')))

    def test_existing_secret_or_overlay_is_never_overwritten(self):
        for filename in ["cloud.env", "compose.yml"]:
            with tempfile.TemporaryDirectory() as directory:
                root = Path(directory)
                (root / filename).write_text("existing-unknown")
                with self.assertRaises(RuntimeError):
                    config.validate_new_paths(root / ".secrets", root / "cloud.env", root / "compose.yml")
                self.assertEqual((root / filename).read_text(), "existing-unknown")

    def test_symlink_targets_are_rejected_even_if_dangling(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory); bad = root / "cloud.env"
            with patch.object(Path, "is_symlink", lambda path: path == bad), self.assertRaises(RuntimeError):
                config.validate_new_paths(root / ".secrets", bad, root / "compose.yml")

    def test_existing_nonprivate_secret_directory_is_rejected(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory); secret_dir = root / ".secrets"; secret_dir.mkdir()
            original = Path.lstat
            class Unsafe:
                st_mode = 0o40755
                st_uid = 0
                st_gid = 0
            with patch.object(Path, "lstat", lambda path: Unsafe() if path == secret_dir else original(path)), self.assertRaises(RuntimeError):
                config.validate_new_paths(secret_dir, secret_dir / "cloud.env", root / "compose.yml")

    def test_delta_is_exactly_the_three_reviewed_keys(self):
        before = {"DATABASE_PASSWORD": "synthetic-existing", "PATH": "/usr/bin"}
        wanted = config.additions(self.credentials())
        after = dict(before, **wanted)
        config.validate_delta(before, after, wanted)
        for bad in [dict(after, DATABASE_PASSWORD="changed"), dict(after, UNREVIEWED="extra"), {k: v for k, v in after.items() if k != "PATH"}]:
            with self.assertRaises(RuntimeError): config.validate_delta(before, bad, wanted)
        with self.assertRaises(RuntimeError): config.validate_delta(dict(before, TENCENT_LIVE_SECRET_KEY="existing"), after, wanted)

    def candidate_fixture(self):
        image = config.IMAGES[0]
        base = {"name": "imstack", "services": {"php-backend": {"image": image, "environment": {"DATABASE_HOSTNAME": "mysql-php"}, "networks": {"imnet": None}},
                                                 "mysql-php": {"image": "mysql:8", "environment": {"PASSWORD": "synthetic-existing"}}}, "networks": {"imnet": {"name": "imstack_imnet"}}}
        wanted = config.additions(self.credentials())
        candidate = copy.deepcopy(base); candidate["services"]["php-backend"]["environment"].update(wanted)
        defaults = {"PATH": "/usr/bin"}
        current = dict(defaults, DATABASE_HOSTNAME="mysql-php")
        return base, candidate, defaults, current, wanted, image

    def test_candidate_validates_full_compose_and_image_defaults(self):
        args = self.candidate_fixture()
        self.assertEqual(config.validate_candidate(*args), dict(args[3], **args[4]))
        args[1]["services"]["php-backend"]["env_file"] = [{"path": "/tmp/private.env"}]
        self.assertEqual(config.validate_candidate(*args), dict(args[3], **args[4]))

    def test_candidate_rejects_other_service_topology_image_or_environment_changes(self):
        for kind in ["other-env", "other-image", "php-image", "network", "default", "mount"]:
            args = self.candidate_fixture(); candidate = args[1]
            if kind == "other-env": candidate["services"]["mysql-php"]["environment"]["PASSWORD"] = "changed"
            if kind == "other-image": candidate["services"]["mysql-php"]["image"] = "mysql:9"
            if kind == "php-image": candidate["services"]["php-backend"]["image"] = config.IMAGES[1]
            if kind == "network": candidate["networks"]["other"] = {}
            if kind == "default": candidate["services"]["php-backend"]["environment"]["PATH"] = "/changed"
            if kind == "mount": candidate["services"]["php-backend"]["volumes"] = [{"source": "/", "target": "/host"}]
            with self.subTest(kind=kind), self.assertRaises(RuntimeError): config.validate_candidate(*args)

    def runtime_fixture(self):
        image = config.IMAGES[0]
        php = {"Id": "a" * 64, "Image": "sha256:" + "d" * 64,
               "Config": {"Image": image, "Env": ["PATH=/usr/bin"], "Labels": {}},
               "State": {"Running": True}, "Mounts": [], "NetworkSettings": {"Networks": {config.NETWORK: {}}},
               "HostConfig": {"RestartPolicy": {"Name": "unless-stopped"}, "PortBindings": {}}}
        live = copy.deepcopy(php)
        live.update(Id="b" * 64, Name="/" + config.LIVE_WORKER)
        live["Config"].update(User="www-data", Entrypoint=["sh"], Cmd=["docker/live-expiry-scheduler.sh"],
                              Labels={"linkx.scope": "test", "linkx.role": "live-expiry-worker"})
        live["HostConfig"].update(ReadonlyRootfs=True, Privileged=False, CapAdd=None, CapDrop=["ALL"], SecurityOpt=["no-new-privileges"], PidsLimit=64,
                                  Tmpfs={"/tmp": "rw,nosuid,nodev,noexec,size=16m,mode=1777", "/var/www/html/runtime": "rw,nosuid,nodev,noexec,size=32m,uid=33,gid=33,mode=0770"})
        return php, live, image

    def test_reviewed_live_worker_identity_and_security(self):
        php, live, image = self.runtime_fixture()
        config.validate_live_identity(live, php, image, live["Id"])
        for key, value in [("Privileged", True), ("CapDrop", []), ("PidsLimit", 1024), ("SecurityOpt", [])]:
            bad = copy.deepcopy(live); bad["HostConfig"][key] = value
            with self.subTest(key=key), self.assertRaises(RuntimeError): config.validate_live_identity(bad, php, image)
        for key, value in [("User", "root"), ("Cmd", ["docker/call-expiry-scheduler.sh"]), ("Labels", {"linkx.scope": "production"})]:
            bad = copy.deepcopy(live); bad["Config"][key] = value
            with self.subTest(key=key), self.assertRaises(RuntimeError): config.validate_live_identity(bad, php, image)

    def test_post_recreation_requires_same_image_source_topology_and_security(self):
        php, live, image = self.runtime_fixture()
        after = copy.deepcopy(live); after["Id"] = "f" * 64
        env = dict(config.environment(live), **config.additions(self.credentials()))
        after["Config"]["Env"] = [key + "=" + value for key, value in env.items()]
        config.assert_runtime_preserved(live, after, env)
        for kind in ["image-id", "image-tag", "tmpfs", "network", "labels", "user", "env"]:
            bad = copy.deepcopy(after)
            if kind == "image-id": bad["Image"] = "sha256:new"
            if kind == "image-tag": bad["Config"]["Image"] = config.IMAGES[1]
            if kind == "tmpfs": bad["HostConfig"]["Tmpfs"]["/tmp"] = "rw,size=128m"
            if kind == "network": bad["NetworkSettings"]["Networks"] = {"other": {}}
            if kind == "labels": bad["Config"]["Labels"]["other"] = "extra"
            if kind == "user": bad["Config"]["User"] = "root"
            if kind == "env": bad["Config"]["Env"].append("UNREVIEWED=extra")
            with self.subTest(kind=kind), self.assertRaises(RuntimeError): config.assert_runtime_preserved(live, bad, env)

    def test_active_rooms_block_without_stop_or_business_method(self):
        with patch.object(config, "schema_and_active_streams", return_value=[]): config.no_active_rooms()
        with patch.object(config, "schema_and_active_streams", return_value=[{"stream_id": "live_synthetic"}]), self.assertRaises(RuntimeError): config.no_active_rooms()

    def test_worker_replacement_can_never_target_call_worker_or_changed_id(self):
        php, live, image = self.runtime_fixture()
        state = {"php": php, "live": live, "others": {config.WORKER: live["Id"]}}
        with patch.object(config, "command") as command, self.assertRaises(RuntimeError):
            config.replace_live_worker(state, php, image, Path("safe.env"), "33", "33")
        command.assert_not_called()
        state["others"] = {config.WORKER: "c" * 64}
        bad = copy.deepcopy(live); bad["Id"] = "e" * 64
        with patch.object(config, "inspect", return_value=bad), patch.object(config, "command") as command, self.assertRaises(RuntimeError):
            config.replace_live_worker(state, php, image, Path("safe.env"), "33", "33")
        command.assert_not_called()

    def test_worker_removal_rechecks_stopped_identity_without_force(self):
        php, live, image = self.runtime_fixture()
        state = {"php": php, "live": live, "others": {config.WORKER: "c" * 64}}
        changed = copy.deepcopy(live); changed["Id"] = "e" * 64; changed["State"]["Running"] = False
        with patch.object(config, "inspect", side_effect=[live, changed]), patch.object(config, "command") as command, self.assertRaises(RuntimeError):
            config.replace_live_worker(state, php, image, Path("safe.env"), "33", "33")
        self.assertEqual(command.call_args_list, [unittest.mock.call(["docker", "stop", "--time", "20", live["Id"]])])

    def test_worker_replacement_argv_contains_only_private_env_path(self):
        php, live, image = self.runtime_fixture()
        state = {"php": php, "live": live, "others": {config.WORKER: "c" * 64}}
        stopped = copy.deepcopy(live); stopped["State"]["Running"] = False
        with patch.object(config, "inspect", side_effect=[live, stopped]), patch.object(config, "command") as command, patch.object(config, "write_worker_environment") as writer:
            config.replace_live_worker(state, php, image, Path("/tmp/private/worker.env"), "33", "33")
        writer.assert_called_once()
        args = command.call_args_list[-1].args[0]
        self.assertEqual(args[args.index("--env-file") + 1], str(Path("/tmp/private/worker.env")))
        self.assertEqual(args[args.index("--name") + 1], config.LIVE_WORKER)
        self.assertEqual(args[args.index("--user") + 1], "www-data")
        self.assertIn("--read-only", args)
        for forbidden in ["-e", "--env", "--privileged", "--volumes-from", "--force", "-f"]: self.assertNotIn(forbidden, args)

    def test_persistence_is_one_exact_file_not_a_directory_delete(self):
        with patch.object(config, "command") as command:
            for target in [config.STACK, config.SECRET_DIR, config.STACK / "compose.prod.yml"]:
                with self.assertRaises(RuntimeError): config.persist_exact_file(Path("synthetic.env"), target, "600")
        command.assert_not_called()

    def test_candidate_rejection_happens_before_persist_or_restart(self):
        base, candidate, defaults, current, wanted, image = self.candidate_fixture()
        php, live, _ = self.runtime_fixture()
        php["Config"]["Env"] = [key + "=" + value for key, value in current.items()]
        state = {"php": php, "live": live, "image_defaults": defaults}
        candidate["services"]["php-backend"]["image"] = config.IMAGES[1]
        real_tempdir = tempfile.TemporaryDirectory
        with patch.object(config.tempfile, "TemporaryDirectory", side_effect=lambda **kwargs: real_tempdir(prefix="offline-live-cloud-")), \
                patch.object(config, "compose_with_current_environment", side_effect=lambda compose, *unused: compose), \
                patch.object(config, "command", side_effect=[json.dumps(base), json.dumps(candidate)]) as command, \
                patch.object(config, "persist_exact_file") as persist, patch.object(config, "replace_live_worker") as replace, \
                self.assertRaises(RuntimeError):
            config.apply_configuration(state, image, self.credentials())
        persist.assert_not_called(); replace.assert_not_called()
        self.assertTrue(all("config" in call.args[0] for call in command.call_args_list))

    def test_full_apply_order_preserves_runtime_and_cleans_temporary_secrets(self):
        base, candidate, defaults, current, wanted, image = self.candidate_fixture()
        php, live, _ = self.runtime_fixture()
        php["Config"]["Env"] = live["Config"]["Env"] = [key + "=" + value for key, value in current.items()]
        state = {"php": php, "live": live, "image_defaults": defaults, "sources": {"app/synthetic.php": "0" * 64},
                 "others": {config.WORKER: "c" * 64}, "overlays": {"synthetic": "hash"}}
        deployed = copy.deepcopy(php); deployed["Id"] = "e" * 64
        deployed["Config"]["Env"] = [key + "=" + value for key, value in dict(current, **wanted).items()]
        new_worker = copy.deepcopy(live); new_worker["Id"] = "f" * 64; new_worker["Config"]["Env"] = deployed["Config"]["Env"]
        actions = []; private_paths = []; renders = []
        real_tempdir = tempfile.TemporaryDirectory
        def temporary(**unused):
            directory = real_tempdir(prefix="offline-live-cloud-"); private_paths.append(Path(directory.name)); return directory
        def run(args, **unused):
            if "config" in args:
                actions.append("render")
                renders.append(args)
                return json.dumps(base if len(renders) == 1 else candidate)
            if args[:4] == ["docker", "exec", config.PHP, "id"]: return "33"
            if "up" in args:
                actions.append("recreate-php")
                self.assertEqual(args[-1], "php-backend")
                self.assertIn("--no-deps", args); self.assertIn("--no-build", args)
                return ""
            raise AssertionError("Unexpected synthetic subprocess")
        def persist(source, target, mode):
            self.assertGreaterEqual(actions.count("render"), 2)
            actions.append("persist-" + mode)
            target.write_bytes(source.read_bytes())
        with real_tempdir(prefix="offline-live-cloud-target-") as directory:
            root = Path(directory); secret_dir = root / ".secrets"; secret_file = secret_dir / "cloud.env"; overlay = root / "compose.yml"
            deployed["Config"]["Labels"]["com.docker.compose.project.config_files"] = ",".join([str(config.STACK / name) for name in config.OVERLAYS] + [str(overlay)])
            with patch.object(config, "SECRET_DIR", secret_dir), patch.object(config, "SECRET_FILE", secret_file), patch.object(config, "NEW_OVERLAY", overlay), \
                    patch.object(config.tempfile, "TemporaryDirectory", side_effect=temporary), \
                    patch.object(config, "compose_with_current_environment", side_effect=lambda compose, *unused: compose), \
                    patch.object(config, "command", side_effect=run), patch.object(config, "validate_new_paths"), \
                    patch.object(config, "verify_unchanged"), patch.object(config, "persist_exact_file", side_effect=persist), \
                    patch.object(config, "inspect", side_effect=lambda name: deployed if name == config.PHP else new_worker), \
                    patch.object(config, "source_snapshot", return_value=state["sources"]), \
                    patch.object(config, "other_identities", return_value=state["others"]), \
                    patch.object(config, "overlay_hashes", return_value=state["overlays"]), \
                    patch.object(config, "no_active_rooms"), \
                    patch.object(config, "replace_live_worker", side_effect=lambda *unused: actions.append("recreate-live")), \
                    contextlib.redirect_stdout(io.StringIO()) as output:
                evidence = config.apply_configuration(state, image, self.credentials())
            self.assertEqual(actions, ["render", "render", "persist-600", "persist-644", "render", "recreate-php", "recreate-live"])
            self.assertTrue(evidence["temporaryFilesRemoved"])
            self.assertTrue(all(not path.exists() for path in private_paths))
            self.assertEqual(set(line.split("=", 1)[0] for line in secret_file.read_text().splitlines()), config.ALLOWED_ENV)
            self.assertEqual(overlay.read_text(), config.overlay_text(secret_file))
            for value in self.credentials().values():
                self.assertNotIn(value, output.getvalue())
                self.assertNotIn(value, json.dumps(evidence))
                self.assertNotIn(value, json.dumps(renders))
                self.assertNotIn(value, overlay.read_text())

    def test_script_never_builds_pulls_migrates_or_changes_business_rows(self):
        source = Path(config.__file__).read_text(encoding="utf-8")
        self.assertNotIn('["docker", "build"', source)
        self.assertNotIn('"docker", "pull"', source)
        self.assertNotIn("LiveExpiryService", source)
        self.assertNotIn("->update(", source)
        self.assertNotIn("->delete(", source)
        self.assertIn('"--no-build", "--pull", "never"', source)
        self.assertEqual(len(config.OVERLAYS), 7)

    def test_unknown_or_production_image_is_rejected_before_docker(self):
        for image in ["production:latest", "linkx-test-php:other", "linkx-test-php:live-expiry-20261020-v99"]:
            with patch.object(config, "command") as command, patch.object(config, "inspect") as inspect, self.assertRaises(RuntimeError):
                config.precheck(image)
            command.assert_not_called(); inspect.assert_not_called()


if __name__ == "__main__":
    unittest.main()
