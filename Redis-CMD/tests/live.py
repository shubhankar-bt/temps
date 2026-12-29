"""Run from Redis-CMD on an isolated Linux test host. Requires Redis 7.4 binaries,
Python 3, NSS_WRAPPER_LIB pointing to libnss_wrapper.so and unused loopback ports.
No kubeconfig or cluster access. Uses only temporary data and random passwords.
"""
import os, subprocess as sp, tempfile, time, secrets, sys
from pathlib import Path

region=sys.argv[1] if len(sys.argv)>1 else 'UAT'
assert region in ('UAT','DEV','PROD')
ns='isolated-'+region.lower()
lab=tempfile.TemporaryDirectory(prefix='fcha-')
base=Path(lab.name)
pw,app=secrets.token_hex(32),secrets.token_hex(32)
env=dict(os.environ,PASS=pw,APP=app,TLS='off',REGION=region,POD_NAMESPACE=ns,
         LD_PRELOAD=os.environ['NSS_WRAPPER_LIB'],NSS_WRAPPER_HOSTS=str(base/'hosts'))
ips=['127.93.42.'+str(i+1) for i in range(3)]
names=['fc-ha-%d.fc-ha.%s.svc.cluster.local'%(i,ns) for i in range(3)]
(base/'hosts').write_text(''.join('%s %s\n'%pair for pair in zip(ips,names)))
processes={}
def folder(i): return base/str(i)
def invoke(i,script,arg,check=True):
    return sp.run(['sh',str(folder(i)/script),arg],env=dict(env,HOSTNAME='fc-ha-'+str(i)),
                  text=True,stdout=sp.PIPE,stderr=sp.STDOUT,timeout=160,check=check)
def start(i,role):
    with (folder(i)/(role+'.log')).open('a') as log:
        processes[i,role]=sp.Popen(['sh',str(folder(i)/'start.sh'),role],
            env=dict(env,HOSTNAME='fc-ha-'+str(i),ROLE=role),stdout=log,stderr=sp.STDOUT)
def cli(i,*args,user='default',port=6379):
    return sp.check_output(['redis-cli','--raw','-h',names[i],'-p',str(port),'--user',user,*args],
           env=dict(env,REDISCLI_AUTH=pw if user=='default' else app),text=True,timeout=6).strip()
def health():
    for _ in range(55):
        r=invoke(0,'manage.sh','status',False)
        if not r.returncode: print(r.stdout,flush=True);return
        if any(p.poll() is not None for (i,_),p in processes.items() if i>=0): break
        time.sleep(1)
    raise RuntimeError(r.stdout)
def stop(p):
    if p.poll() is None:
        p.terminate()
        try:p.wait(8)
        except sp.TimeoutExpired:p.kill();p.wait()
try:
    for i in range(3):
        d=folder(i);d.mkdir()
        for script in Path('scripts').glob('*.sh'):
            # Emulate per-container filesystem and DNS. Only bind loopback.
            s=script.read_text().replace('/scripts/',str(d)+'/').replace('/data',str(d))
            s=s.replace('/tmp/service.acl',str(d)+'/$ROLE.acl').replace('/tmp/seed.',str(d)+'/seed.')
            s=s.replace('bind 0.0.0.0','bind '+ips[i])
            (d/script.name).write_text(s)
        invoke(i,'manage.sh','verify')
    if region=='DEV':
        invoke(0,'seed.sh','empty')
    else:
        assert invoke(0,'seed.sh','empty',False).returncode!=0
        assert invoke(0,'seed.sh','restore',False).returncode!=0
        source=sp.Popen(['redis-server','--port','16380','--bind','127.0.0.1','--dir',str(folder(0)),'--save',''],stdout=sp.DEVNULL)
        try:
            for _ in range(7):
                if source.poll() is not None:raise RuntimeError('Source exited')
                if _>5:break
                time.sleep(.03)
            for args in [('set','test:session','existing','EX','600'),('save',)]:
                assert sp.check_output(['redis-cli','-p','16380',*args],text=True).strip()=='OK'
        finally:stop(source)
        print(invoke(0,'seed.sh','restore').stdout,flush=True)
        assert invoke(0,'manage.sh','switch',False).returncode!=0
    for i in range(3):
        invoke(i,'manage.sh','release')
        for role in ['sentinel','redis']:start(i,role)
    health()
    for i in range(3):
        for role in ['sentinel','redis']:invoke(i,'probe.sh',role)
        if region!='DEV':
            assert cli(i,'get','test:session',user='fincore')=='existing'
            assert 0<int(cli(i,'ttl','test:session'))<=600
    assert cli(0,'config','get','maxmemory',user='fincore').startswith('NOPERM')
    assert cli(0,'sentinel','failover','fincore',user='fincore',port=26379).startswith('NOPERM')
    assert cli(0,'set','test:sample','verified','EX','300',user='fincore')=='OK'
    time.sleep(1)
    for i in range(3): assert cli(i,'get','test:sample')=='verified'
    java=None
    if region=='UAT' and os.environ.get('SPRING_TEST_CP'):
        java=sp.Popen(['java','-Djdk.net.hosts.file='+str(base/'hosts'),'-cp',os.environ['SPRING_TEST_CP'],
            'tests/ClientSmoke.java',str(base/'ready'),str(base/'resume')],
            env=dict(os.environ,FC_HA_NAMESPACE=ns,FC_HA_PASSWORD=app))
        processes[-1,'spring']=java
        for _ in range(45):
            if java.poll()!=None: raise RuntimeError('Spring client exited')
            if (base/'ready').exists(): break
            time.sleep(1)
        assert (base/'ready').exists()
        for i in range(3): assert cli(i,'get','test:spring')=='alive'
    if region=='DEV':
        print(invoke(0,'manage.sh','switch').stdout,flush=True)
    else:
        # Crash our isolated primary and its Sentinel only.
        for role in ['sentinel','redis']:
            p=processes[0,role];p.kill();p.wait()
        for _ in range(55):
            new=cli(1,'sentinel','get-master-addr-by-name','fincore',port=26379).splitlines()[0]
            if new in names[1:]:break
            time.sleep(1)
        assert new in names[1:]
        assert cli(names.index(new),'get','test:session')=='existing'
        time.sleep(3)
        for role in ['sentinel','redis']:start(0,role)
        if java: (base/'resume').touch()
    health()
    assert cli(0,'role').splitlines()[0]=='slave'
    assert cli(0,'get','test:sample')=='verified'
    if java: assert java.wait(timeout=70)==0
    print(region,'PASS',flush=True)
except Exception as exc:
    if isinstance(exc,sp.CalledProcessError): print(exc.stdout)
    for f in base.glob('*/*.log'):
        print(f.parent.name,f.name,f.read_text()[-800:].replace(pw,'***').replace(app,'***'))
    raise
finally:
    for p in processes.values():stop(p)
    lab.cleanup()
