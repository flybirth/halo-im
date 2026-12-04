"""Read-only persistence evidence for one exact test A -> B file probe.

Never logs in a mobile/browser account, sends a message, modifies a database,
fetches an attachment, or prints credentials, message IDs, content or URLs.
Only the existing nongchang-test SSH alias and its verified Mongo container are
accepted. Synthetic file names must carry this run's 24-hex nonce. Approved
matrix mode queries eight exact fixtures; offline mode queries one 235520-byte
fixture. Neither mode can select arbitrary files or accounts.

Usage (after the matrix sends have finished):
  python file-server-evidence.py --run <fixture_run> --query-test-server
  python file-server-evidence.py --run <fixture_run> --mode offline --query-test-server

Without --query-test-server, execution is refused. Importing this module and
building its fixed query are offline operations.
"""

import argparse
import json
import os
from pathlib import Path
import re
import subprocess
import sys


SIZES = [129, 235520, 1048576, 235520, 129, 235520, 10485760, 235520]
APPROVED_SIZES = {"matrix": tuple(SIZES), "offline": (235520,)}
MARKER = "LINKX_FILE_SERVER_EVIDENCE "


def validate_run(value):
    if not isinstance(value, str) or not re.fullmatch(r"[a-f0-9]{24}", value):
        raise ValueError("INVALID_FIXTURE_RUN")
    return value


def validate_mode(value):
    if not isinstance(value, str) or value not in APPROVED_SIZES:
        raise ValueError("INVALID_PROBE_MODE")
    return value


def mongo_script(run, mode="matrix"):
    """The only DB commands are authentication and one bounded aggregate."""
    validate_run(run)
    validate_mode(mode)
    return r"""
try {
  const run = __RUN__;
  const mode = __MODE__;
  const sizes = __SIZES__;
  const sender = 'user_ec09888ce1786563';
  const receiver = 'user_e3ad4446be1a8eec';
  const conversation = 'si_' + [sender, receiver].sort().join('_');
  const names = sizes.map((_, i) => 'LINKX-FILE-QA-' + run + '-' + (i+1) + '.bin');
  const namePattern = '"fileName"\\s*:\\s*"(?:' +
    names.map(name => name.replace(/\./g, '\\.')).join('|') + ')"';
  const username = process.env.MONGO_INITDB_ROOT_USERNAME;
  const password = process.env.MONGO_INITDB_ROOT_PASSWORD;
  if (username !== 'root' || !password ||
      process.env.MONGO_INITDB_DATABASE !== 'openim_v3') throw new Error('GUARD');
  const authentication = db.getSiblingDB('admin').auth(username, password);
  if (!(authentication === 1 || authentication?.ok === 1)) throw new Error('AUTH');
  const match = {
    'msgs.msg.send_id': sender,
    'msgs.msg.recv_id': receiver,
    'msgs.msg.content_type': 105,
    'msgs.msg.session_type': 1,
    'msgs.msg.content': {$regex: namePattern}
  };
  const rows = db.getSiblingDB('openim_v3').getCollection('msg').aggregate([
    {$match: {doc_id: {$regex: '^' + conversation + ':[0-9]+$'}}},
    {$unwind: '$msgs'},
    {$match: match},
    {$project: {
      _id: 0,
      content: '$msgs.msg.content',
      client: '$msgs.msg.client_msg_id',
      server: '$msgs.msg.server_msg_id',
      seq: '$msgs.msg.seq',
      platform: '$msgs.msg.sender_platform_id',
      group: '$msgs.msg.group_id',
      revoked: '$msgs.revoke',
      deleted: '$msgs.del_list'
    }},
    {$limit: 129}
  ], {maxTimeMS: 15000, allowDiskUse: false}).toArray();
  if (rows.length > 128) throw new Error('ROW_LIMIT');
  const result = names.map((name, i) => ({
    sample: i + 1, expected_bytes: sizes[i], persisted_rows: 0,
    distinct_client_ids: 0, distinct_server_ids: 0, distinct_sequences: 0,
    metadata_matches: true, recipient_not_deleted_or_revoked: true
  }));
  const seen = names.map(() => ({client: new Set(), server: new Set(), seq: new Set()}));
  for (const row of rows) {
    let file;
    try { file = JSON.parse(row.content); } catch (_) { throw new Error('CONTENT'); }
    const index = names.indexOf(file?.fileName);
    if (index < 0) throw new Error('NAME');
    const item = result[index];
    item.persisted_rows++;
    const seq = String(row.seq ?? '');
    item.metadata_matches &&= Number(file.fileSize) === sizes[index] &&
      Number(row.platform) === 2 && !row.group &&
      typeof row.client === 'string' && row.client.length > 0 &&
      typeof row.server === 'string' && row.server.length > 0 &&
      /^[1-9][0-9]*$/.test(seq);
    item.recipient_not_deleted_or_revoked &&= !row.revoked &&
      (!Array.isArray(row.deleted) || !row.deleted.includes(receiver));
    seen[index].client.add(row.client);
    seen[index].server.add(row.server);
    seen[index].seq.add(seq);
  }
  for (let i = 0; i < result.length; i++) {
    result[i].distinct_client_ids = seen[i].client.size;
    result[i].distinct_server_ids = seen[i].server.size;
    result[i].distinct_sequences = seen[i].seq.size;
    if (!result[i].persisted_rows) {
      result[i].metadata_matches = false;
      result[i].recipient_not_deleted_or_revoked = false;
    }
  }
  print('LINKX_FILE_SERVER_EVIDENCE ' + JSON.stringify({
    schema: 1, fixture_run: run, mode, test_only: true, database_writes: 0,
    scope: 'dedicated_a_to_b_server_persistence',
    recipient_app_rendering_verified: false,
    samples: result,
    passed: result.every(item => item.persisted_rows === 1 &&
      item.distinct_client_ids === 1 && item.distinct_server_ids === 1 &&
      item.distinct_sequences === 1 && item.metadata_matches &&
      item.recipient_not_deleted_or_revoked)
  }));
} catch (_) {
  print('LINKX_FILE_SERVER_EVIDENCE ' + JSON.stringify({
    schema: 1, passed: false, error: 'SERVER_READ_FAILED'
  }));
  quit(1);
}
""".replace("__RUN__", json.dumps(run)).replace(
        "__MODE__", json.dumps(mode),
    ).replace("__SIZES__", json.dumps(APPROVED_SIZES[mode]))


def remote_script(run, mode="matrix"):
    validate_run(run)
    validate_mode(mode)
    # The fixed script is passed through SSH stdin, not a temporary remote file.
    # Mongo credentials remain inside the already-running container environment.
    return """
import json, os, pathlib, subprocess
def command(args, **kwargs):
    return subprocess.run(args, check=True, capture_output=True, text=True,
                          timeout=25, **kwargs).stdout
try:
    if os.geteuid() != 0:
        raise RuntimeError('GUARD')
    if not pathlib.Path('/etc/nginx/sites-enabled/test.linkx.buzz.conf').is_file():
        raise RuntimeError('GUARD')
    if '172.31.46.63' not in command(['hostname', '-I']).split():
        raise RuntimeError('GUARD')
    summary = json.loads(command(['docker', 'inspect', '--format',
      '{{json .Config.Labels}}', 'imstack-mongo-1']))
    if summary.get('com.docker.compose.project') != 'imstack' or \\
       summary.get('com.docker.compose.service') != 'mongo' or \\
       summary.get('com.docker.compose.project.working_dir') != '/opt/openim-stack':
        raise RuntimeError('GUARD')
    raw = command(['docker', 'exec', '-i', 'imstack-mongo-1', 'mongosh',
       '--quiet', '--norc', '--host', '127.0.0.1', '--port', '27017',
       '--file', '/dev/stdin'], input=__MONGO__)
    lines = [line for line in raw.splitlines()
             if line.startswith('LINKX_FILE_SERVER_EVIDENCE ')]
    if len(lines) != 1:
        raise RuntimeError('OUTPUT')
    print(lines[0], flush=True)
except Exception:
    print('LINKX_FILE_SERVER_EVIDENCE ' +
          json.dumps({'schema': 1, 'passed': False, 'error': 'SERVER_READ_FAILED'}),
          flush=True)
    raise SystemExit(1)
""".replace("__MONGO__", repr(mongo_script(run, mode)))


def safe_result(value, run, mode="matrix"):
    """Validate every output key; never forward unexpected remote data."""
    validate_run(run)
    validate_mode(mode)
    sizes = APPROVED_SIZES[mode]
    expected_keys = {
        "schema", "fixture_run", "mode", "test_only", "database_writes", "scope",
        "recipient_app_rendering_verified", "samples", "passed",
    }
    if not isinstance(value, dict) or set(value) != expected_keys:
        raise ValueError("UNEXPECTED_REMOTE_SCHEMA")
    if (type(value["schema"]) is not int or value["schema"] != 1
            or value["fixture_run"] != run or value["mode"] != mode
            or value["test_only"] is not True
            or type(value["database_writes"]) is not int
            or value["database_writes"] != 0
            or value["scope"] != "dedicated_a_to_b_server_persistence"
            or value["recipient_app_rendering_verified"] is not False
            or type(value["passed"]) is not bool):
        raise ValueError("UNEXPECTED_REMOTE_SCOPE")
    samples = value["samples"]
    if not isinstance(samples, list) or len(samples) != len(sizes):
        raise ValueError("INVALID_SAMPLE_COUNT")
    sample_keys = {
        "sample", "expected_bytes", "persisted_rows", "distinct_client_ids",
        "distinct_server_ids", "distinct_sequences", "metadata_matches",
        "recipient_not_deleted_or_revoked",
    }
    for index, sample in enumerate(samples):
        if not isinstance(sample, dict) or set(sample) != sample_keys:
            raise ValueError("UNEXPECTED_SAMPLE_SCHEMA")
        if (type(sample["sample"]) is not int or sample["sample"] != index + 1
                or type(sample["expected_bytes"]) is not int
                or sample["expected_bytes"] != sizes[index]):
            raise ValueError("UNEXPECTED_SAMPLE_IDENTITY")
        for key in ("persisted_rows", "distinct_client_ids",
                    "distinct_server_ids", "distinct_sequences"):
            if type(sample[key]) is not int or not 0 <= sample[key] <= 128:
                raise ValueError("UNEXPECTED_SAMPLE_COUNT")
        if type(sample["metadata_matches"]) is not bool or \
                type(sample["recipient_not_deleted_or_revoked"]) is not bool:
            raise ValueError("UNEXPECTED_SAMPLE_FACT")
    passed = all(
        all(sample[key] == 1 for key in ("persisted_rows", "distinct_client_ids",
                                        "distinct_server_ids", "distinct_sequences"))
        and sample["metadata_matches"] and sample["recipient_not_deleted_or_revoked"]
        for sample in samples
    )
    if value["passed"] is not passed:
        raise ValueError("INCONSISTENT_VERDICT")
    return value


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--run", required=True)
    parser.add_argument("--mode", choices=tuple(APPROVED_SIZES), default="matrix")
    parser.add_argument("--query-test-server", action="store_true")
    args = parser.parse_args()
    run = validate_run(args.run)
    mode = validate_mode(args.mode)
    if not args.query_test_server:
        raise ValueError("EXPLICIT_TEST_QUERY_REQUIRED")
    if os.name != "nt":
        raise ValueError("EXPECTED_EXISTING_WINDOWS_TEST_SSH_CONTEXT")
    key_root = Path(os.environ["LOCALAPPDATA"]) / "linkx-tools"
    keys = [path for path in key_root.glob("ssh-test-*/test.pem") if path.is_file()]
    if len(keys) != 1:
        raise ValueError("TEST_SSH_KEY_AMBIGUOUS")
    base = ["ssh.exe", "-i", str(keys[0]), "-o", "BatchMode=yes",
            "-o", "StrictHostKeyChecking=yes", "-o", "ConnectTimeout=10"]
    configured = subprocess.run(
        base + ["-G", "nongchang-test"], check=True, capture_output=True,
        text=True, timeout=15,
    ).stdout
    fields = {}
    for line in configured.splitlines():
        key, _, value = line.partition(" ")
        if key in {"hostname", "user", "port"}:
            fields[key] = value
    if fields != {"hostname": "18.163.189.73", "user": "ubuntu", "port": "22"}:
        raise ValueError("TEST_SSH_TARGET_MISMATCH")
    response = subprocess.run(
        base + ["nongchang-test", "sudo -n python3 -"],
        input=remote_script(run, mode), capture_output=True, text=True, timeout=65,
    )
    # No raw stdout/stderr or exception text is ever forwarded.
    lines = [line for line in response.stdout.splitlines() if line.startswith(MARKER)]
    if response.returncode != 0 or len(lines) != 1:
        raise ValueError("TEST_SERVER_READ_FAILED")
    result = safe_result(json.loads(lines[0][len(MARKER):]), run, mode)
    print(json.dumps(result, separators=(",", ":")), flush=True)
    return 0 if result["passed"] else 2


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except Exception:
        print(json.dumps({
            "schema": 1, "passed": False, "test_only": True,
            "error": "FILE_SERVER_EVIDENCE_UNAVAILABLE",
        }), flush=True)
        raise SystemExit(1)
