// Accept transport variations of ONE repository, never alternate repositories.
// GitHub credentials may appear in origin URLs. Read from stdin, never argv,
// and emit only fixed diagnostic codes: no raw URL, userinfo or exception text.
import { resolve } from 'node:path';
import { pathToFileURL } from 'node:url';

const expectedPath = /^\/flybirth\/linkx-im(?:\.git)?\/?$/i;
const result = (accepted, reason, transport = 'unknown', host = 'unknown') =>
  ({ accepted, reason, transport, host });

export function inspectCheckoutOrigin(value) {
  if (typeof value !== 'string' || !value || value.length > 8192 || /[\s\\\x00-\x1f\x7f]/.test(value)) {
    return result(false, 'invalid_format');
  }

  // Git's scp-like SSH form has no URI scheme. Do not accept local paths or
  // arbitrary SSH config aliases as proof of the GitHub repository identity.
  if (!value.includes('://')) {
    const scp = /^git@(github\.com):\/?(flybirth\/linkx-im(?:\.git)?\/?)$/i.exec(value);
    return scp
      ? result(true, 'verified', 'scp', 'github.com')
      : result(false, 'unsupported_scp_or_local_path');
  }

  // Check the raw path as well as the URL host. WHATWG URL parsing otherwise
  // normalizes dot segments, backslashes and some encoded path separators.
  const parts = /^(https|ssh):\/\/([^/?#]+)(\/[^?#]*)$/i.exec(value);
  if (!parts) return result(false, 'unsupported_url_format');
  const authority = parts[2].split('@');
  if (authority.length > 2 || !/^(?:github\.com|ssh\.github\.com)(?::\d+)?$/i.test(authority.at(-1))) {
    return result(false, 'invalid_authority');
  }
  let url;
  try { url = new URL(value); } catch { return result(false, 'invalid_url'); }
  const transport = url.protocol === 'https:' ? 'https' : 'ssh';
  const host = ['github.com', 'ssh.github.com'].includes(url.hostname.toLowerCase())
    ? url.hostname.toLowerCase() : 'other';
  if (host === 'other') return result(false, 'unexpected_host', transport, host);
  if (!expectedPath.test(parts[3])) return result(false, 'unexpected_repository', transport, host);

  if (transport === 'https') {
    if (host !== 'github.com' || (url.port && url.port !== '443')) {
      return result(false, 'unexpected_https_endpoint', transport, host);
    }
    // Username/token/password are transport credentials, not repository identity.
    return result(true, 'verified', transport, host);
  }

  const expectedPort = host === 'ssh.github.com' ? '443' : '22';
  if (url.username !== 'git' || url.password || (url.port && url.port !== expectedPort)) {
    return result(false, 'unexpected_ssh_endpoint', transport, host);
  }
  return result(true, 'verified', transport, host);
}

async function main() {
  if (process.argv.length !== 2) {
    process.stderr.write('Usage: supply the checkout origin on stdin (never command arguments).\n');
    process.exitCode = 64;
    return;
  }
  let raw = '';
  try {
    process.stdin.setEncoding('utf8');
    for await (const chunk of process.stdin) {
      raw += chunk;
      if (raw.length > 8192) break;
    }
    const check = inspectCheckoutOrigin(raw);
    raw = '';
    if (!check.accepted) {
      process.stderr.write(`BLOCKED: checkout origin is not the LINKX repository (reason=${check.reason}; transport=${check.transport}; host=${check.host}; raw URL omitted).\n`);
      process.exitCode = 2;
      return;
    }
    process.stdout.write(`Repository identity verified: github.com/flybirth/linkx-im (${check.transport}).\n`);
  } catch {
    process.stderr.write('BLOCKED: unable to inspect checkout origin; details omitted to protect credentials.\n');
    process.exitCode = 2;
  }
}

if (process.argv[1] && import.meta.url === pathToFileURL(resolve(process.argv[1])).href) {
  await main();
}
