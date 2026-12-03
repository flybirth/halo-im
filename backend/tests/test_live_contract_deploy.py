"""Local, no-network tests for live-only publication scope and safety gates."""
import contextlib
import io
from pathlib import Path
import unittest
from unittest.mock import patch

import deploy_live_contract_staging as release


class LiveContractDeploymentTest(unittest.TestCase):
    def test_no_live_ack_is_needed_for_empty_list(self):
        release.check_active_streams([], [])

    def test_exact_ack_allows_only_the_reviewed_old_stream(self):
        stream = "live_8737654b3e8ee663e0af"
        release.check_active_streams([{"stream_id": stream}], [stream])

    def test_another_live_room_blocks_even_with_old_stream_ack(self):
        stream = "live_8737654b3e8ee663e0af"
        with contextlib.redirect_stdout(io.StringIO()), self.assertRaises(RuntimeError):
            release.check_active_streams([{"stream_id": stream}, {"stream_id": "live_00000000000000000000"}], [stream])

    def test_unacknowledged_live_room_blocks(self):
        with contextlib.redirect_stdout(io.StringIO()), self.assertRaises(RuntimeError):
            release.check_active_streams([{"stream_id": "live_8737654b3e8ee663e0af"}], [])

    def test_only_live_routes_can_be_excluded_from_comparison(self):
        old = "Route::post('front/api/logout', 'User@logout');\n// live\n"
        new = old + "Route::post('front/api/live/heartbeat', 'Live@heartbeat');\n"
        self.assertEqual(release.semantic_lines(old, "front/api/live/"), release.semantic_lines(new, "front/api/live/"))
        changed = new.replace("User@logout", "Other@logout")
        self.assertNotEqual(release.semantic_lines(old, "front/api/live/"), release.semantic_lines(changed, "front/api/live/"))

    def test_live_translation_filter_does_not_hide_other_content(self):
        self.assertEqual(release.semantic_lines("'live.a' => 'x',\n'auth.a' => 'y',", "'live."), ["'auth.a' => 'y',"])

    def test_dockerfile_copies_exactly_the_reviewed_files(self):
        source = (Path(__file__).parents[1] / "docker" / release.DOCKERFILE).read_text(encoding="utf-8")
        copies = [line.split()[1:] for line in source.splitlines() if line.startswith("COPY ")]
        self.assertEqual(copies, [[item, item] for item in release.PATCH + (release.CHECK,)])
        self.assertNotIn("COPY .", source)
        self.assertIn("php tests/verify_live_runtime_contract.php", source)

    def test_call_group_and_push_are_preserved_not_patched(self):
        self.assertFalse(set(release.PATCH) & set(release.PRESERVE))
        for path in ["app/controller/CallController.php", "app/service/OpenImService.php", "OpenImSdk/src/Core/Utils.php", "app/controller/PushController.php", "app/service/AndroidPushService.php"]:
            self.assertIn(path, release.PRESERVE)
        self.assertIn("compose.android-push-test.yml", release.COMPOSE_FILES)
        self.assertIn("compose.group-token-test.yml", release.COMPOSE_FILES)
        self.assertIn("compose.call-state-test.yml", release.COMPOSE_FILES)

    def test_missing_schema_aborts_without_migration(self):
        with patch.object(release, "command", return_value='{"columns": {}, "active": []}') as command:
            with self.assertRaises(RuntimeError):
                release.schema_and_active_streams()
            self.assertEqual(command.call_count, 1)
            php = command.call_args.args[0][-1]
            self.assertIn("SHOW COLUMNS", php)
            for forbidden in ["expireStaleHosts", "UPDATE ", "ALTER TABLE", "DELETE ", "INSERT "]:
                self.assertNotIn(forbidden, php)


if __name__ == "__main__":
    unittest.main()
