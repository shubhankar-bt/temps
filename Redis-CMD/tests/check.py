"""Offline checks. Run python3 tests/check.py from Redis-CMD with PyYAML."""
from pathlib import Path
import subprocess, os, tempfile, yaml, re
P=Path
subprocess.run(['bash','-n','ha.sh'],check=True)
for script in P('scripts').glob('*.sh'):
    subprocess.run(['sh','-n',script],check=True)
    assert b'\r' not in script.read_bytes()
cmd=P('ha.cmd').read_text()
for label in re.findall(r'(?:goto |call :)(\w+)',cmd):
    assert '\n:'+label+'\n' in cmd
spring=yaml.safe_load(P('app/application-redis-ha.yml').read_text())['spring']['data']['redis']
assert spring['ssl']['enabled'] is False and len(spring['sentinel']['nodes'])==3
assert all('.${FC_HA_NAMESPACE}.' in h for h in spring['sentinel']['nodes'])
client=yaml.safe_load(P('app/client-fragment.yaml').read_text())['spec']['template']
assert client['spec']['containers'][0]['env'][0]['valueFrom']['fieldRef']['fieldPath']=='metadata.namespace'
with tempfile.TemporaryDirectory() as td:
    home=P(td)
    conf=home/'.config/fc-ha'
    conf.mkdir(parents=True)
    cfg=home/'config with space'
    cfg.touch()
    image='registry.example/redis@sha256:'+'a'*64
    for i,f in enumerate(('admin.txt','app.txt')):
        (home/f).write_text(str(i)*64)
    stub=home/'kubectl'
    stub.write_text(r'''#!/bin/bash
set -eu
[[ "$1" == --kubeconfig && "$2" == "$HOME/config with space" && "$4" == test && "$5" == -n && "$6" == "$NS_TEST" ]]
shift 6
echo "$*" >> "$HOME/log"
case "$*" in
  'config view'*) echo https://test;;
  'get namespace '*) echo uid;;
  'get configmap fc-ha-settings -o'*) echo "$REG:off";;
  'get pvc/data-fc-ha-0 '*) echo -n "$STALE";;
  'create '*'-f -') cat > "$HOME/rendered";;
esac
''')
    stub.chmod(0o700)
    for region in ('DEV','UAT','PROD'):
        ns='test-'+region.lower()
        env=dict(os.environ,HOME=td,REG=region,PATH=td+':'+os.environ['PATH'],NS_TEST=ns,STALE='')
        data=f'CFG={cfg}\nCTX=test\nAPI=https://test\nNS={ns}\nNSUID=uid\nTLS=off\nSTORAGE=test\nKEYDIR={td}\nIMAGE={image}\n'
        file=conf/(region+'.env')
        file.write_text(data)
        def run(action,ok=True,answer=None):
            res=subprocess.run(['bash','ha.sh',region,action],input=answer or region+'-'+action+'\n',env=env,text=True,capture_output=True)
            assert (res.returncode==0)==ok,(action,res.stdout,res.stderr)
        run('check')
        run('install',False,'wrong\n')
        env['STALE']='pvc/old'
        run('install',False)
        env['STALE']=''
        for invalid in [data.replace('uid','wrong'),data.replace('TLS=off','TLS=on'),data.replace('NS='+ns,'NS='),data.replace('https://test','https://wrong')]:
            file.write_text(invalid)
            run('install',False)
        file.write_text(data)
        before=(home/'log').read_text().count('create secret generic')
        run('install')
        assert (home/'log').read_text().count('create secret generic')==before+2
        for action in ('pods','verify','restore','start','status'): run(action)
        for action in ('switch','demo'): run(action,region=='DEV')
        render=(home/'rendered').read_text()
        assert 'replace-me' not in render and '/cert' not in render
        svc,pdb,policy,sts=list(yaml.safe_load_all(render))
        assert all('namespace' not in doc['metadata'] for doc in (svc,pdb,policy,sts))
        spec=sts['spec']
        assert spec['replicas']==3 and spec['volumeClaimTemplates'][0]['spec']['storageClassName']=='test'
        assert spec['selector']['matchLabels']==svc['spec']['selector']==pdb['spec']['selector']['matchLabels']==policy['spec']['podSelector']['matchLabels']==spec['template']['metadata']['labels']
        assert policy['spec']['ingress'][0]['from'][1]['podSelector']['matchLabels']==client['metadata']['labels']
        for c in spec['template']['spec']['containers']:
            assert c['image']==image and c['env'][-1]['valueFrom']['fieldRef']['fieldPath']=='metadata.namespace'
        print(region,'launcher and manifest checks passed')
    assert 'fc-ha-tls' not in (home/'log').read_text()
