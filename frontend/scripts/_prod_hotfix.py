import os
import sys
import paramiko

log_path = r'e:\yn-work\im\linkx-im\frontend\scripts\_prod_hotfix.log'

def log(msg):
    with open(log_path, 'a', encoding='utf-8') as handle:
        handle.write(str(msg) + '\n')

log('start')
host, port = '127.0.0.1', 10025
key_path = r'E:\yn-work\服务器配置\IM服务器\im.pem'
local_ctrl = r'e:\yn-work\im\linkx-im\backend\app\controller\admin\MeetingController.php'
local_svc = r'e:\yn-work\im\linkx-im\backend\app\service\MeetingPermissionApplyService.php'
if not os.path.isfile(key_path):
    log('NO_KEY ' + key_path)
    sys.exit(1)
if not os.path.isfile(local_ctrl):
    log('NO_CTRL')
    sys.exit(1)
try:
    key = paramiko.RSAKey.from_private_key_file(key_path)
except Exception:
    try:
        key = paramiko.Ed25519Key.from_private_key_file(key_path)
    except Exception as e:
        log('KEY_LOAD_FAIL ' + type(e).__name__ + ' ' + str(e))
        sys.exit(1)
client = paramiko.SSHClient()
client.set_missing_host_key_policy(paramiko.AutoAddPolicy())
try:
    client.connect(hostname=host, port=port, username='ubuntu', pkey=key, timeout=20, allow_agent=False, look_for_keys=False)
except Exception as e:
    log('CONNECT_FAIL ' + type(e).__name__ + ' ' + str(e))
    sys.exit(1)
log('connected')

def run(cmd):
    stdin, stdout, stderr = client.exec_command(cmd, timeout=90)
    out = stdout.read().decode('utf-8', 'replace')
    err = stderr.read().decode('utf-8', 'replace')
    code = stdout.channel.recv_exit_status()
    return code, out, err

code, out, err = run("docker ps --format '{{.Names}}'")
log('docker-ps ' + str(code))
log(out)
if err:
    log('docker-ps-err ' + err)
names = [n.strip() for n in out.splitlines() if 'php-backend' in n]
if not names:
    log('NO_PHP_CONTAINER')
    client.close()
    sys.exit(2)
container = names[0]
log('using ' + container)
remote_dir = '/tmp/linkx-admin-hotfix'
run('mkdir -p %s/controller %s/service' % (remote_dir, remote_dir))
sftp = client.open_sftp()
sftp.put(local_ctrl, remote_dir + '/controller/MeetingController.php')
if os.path.isfile(local_svc):
    sftp.put(local_svc, remote_dir + '/service/MeetingPermissionApplyService.php')
sftp.close()
log('uploaded')
cmds = [
    'docker cp %s/controller/MeetingController.php %s:/var/www/html/app/controller/admin/MeetingController.php' % (remote_dir, container),
    'docker cp %s/service/MeetingPermissionApplyService.php %s:/var/www/html/app/service/MeetingPermissionApplyService.php' % (remote_dir, container),
    "docker exec %s grep -n \"name('users')\" /var/www/html/app/controller/admin/MeetingController.php" % container,
    'docker restart %s' % container,
]
for cmd in cmds:
    c, o, e = run(cmd)
    log('CMD ' + cmd)
    log('exit ' + str(c))
    if o:
        log(o[:2000])
    if e:
        log('ERR ' + e[:1000])
    if c != 0 and 'grep' not in cmd:
        client.close()
        sys.exit(c or 1)
client.close()
log('DONE')
