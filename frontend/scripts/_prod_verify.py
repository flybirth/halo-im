import paramiko

log_path = r'e:\yn-work\im\linkx-im\frontend\scripts\_prod_hotfix.log'
key_path = r'E:\yn-work\服务器配置\IM服务器\im.pem'

def log(msg):
    with open(log_path, 'a', encoding='utf-8') as handle:
        handle.write(str(msg) + '\n')

try:
    key = paramiko.RSAKey.from_private_key_file(key_path)
except Exception:
    key = paramiko.Ed25519Key.from_private_key_file(key_path)
client = paramiko.SSHClient()
client.set_missing_host_key_policy(paramiko.AutoAddPolicy())
client.connect('127.0.0.1', 10025, username='ubuntu', pkey=key, timeout=20, allow_agent=False, look_for_keys=False)

def run(cmd):
    stdin, stdout, stderr = client.exec_command(cmd, timeout=60)
    out = stdout.read().decode('utf-8', 'replace')
    err = stderr.read().decode('utf-8', 'replace')
    code = stdout.channel.recv_exit_status()
    return code, out, err

c, o, e = run("docker exec imstack-php-backend-1 php -l /var/www/html/app/controller/admin/MeetingController.php")
log('php-l ' + str(c) + ' ' + o + e)
c, o, e = run("curl -sS -o /tmp/mp.json -w '%{http_code}' 'http://127.0.0.1:5781/admin/api/meeting/user-permissions?keyword=13772887666&page=1&page_size=20'")
log('http ' + str(c) + ' ' + o + e)
c, o, e = run('head -c 400 /tmp/mp.json; echo')
log('body ' + o)
client.close()
log('VERIFY_DONE')
