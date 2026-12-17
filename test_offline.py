"""Tests for the exact self-contained file. No Proxmox or network needed."""
from pathlib import Path
import unittest, base64
from unittest.mock import patch, Mock
from types import SimpleNamespace
text=(Path(__file__).resolve().parent/'install.sh').read_text()
module={'__name__':'test'}
exec(compile(text.split("<<'MCX_PYTHON'\n")[1].rsplit('MCX_PYTHON',1)[0],'install.sh','exec'),module)
card,parse,code,stop=[module[k] for k in ['card','parse','code','Stop']]
ka,kb=[base64.b64encode(bytes([n])*32).decode() for n in [1,2]]
a=card('A',ka,'1'*32,'relay.example.org')
b=card('B',kb,'2'*32,'')
class InstallerTest(unittest.TestCase):
    def test_join_no_domain(self):
        args=SimpleNamespace(role='B',lab=False,join=True,alias='Lake Chat')
        with patch('builtins.input',return_value='') as ask:
            self.assertEqual(module['identity'](args,'192.168.4.9'),('B','','Lake Chat','privat',''))
            self.assertEqual(ask.call_count,1)
            self.assertIn('Anzeigename',ask.call_args.args[0])
        with patch('builtins.input',side_effect=['bad|name','Other name']):
            self.assertEqual(module['identity'](args,'192.168.4.9')[2],'Other name')
    def test_public_target(self):
        with patch('builtins.input',side_effect=['10.4.1.1','https://a.example.org','a.example.org:80','home.example.org','neu','MeshX.Example.Org:51942','']):
            self.assertEqual(module['ask_endpoint'](),'meshx.example.org')
    def test_custom_guest(self):
        tag='mcx-lab-v2-'+'f'*32+'-lake-host'
        with patch.dict(module,run=lambda *args:'hostname: lake-host\nunprivileged: 1\ndescription: '+tag):
            self.assertEqual(module['marker'](200,True,tag)[1],tag)
            with self.assertRaises(stop):module['marker'](200,False)
            with self.assertRaises(stop):module['marker'](200,True,'other')
        with patch.dict(module,run=lambda *args:'hostname: wrong\nunprivileged: 1\ndescription: '+tag):
            with self.assertRaises(stop):module['marker'](200,True)
    def test_network_menu(self):
        with patch('builtins.input',return_value='2'):
            self.assertEqual(module['pick']('LAN',['v0','v1']),'v1')
        with patch('builtins.input',return_value=''):
            self.assertEqual(module['pick']('Platte',['a','b'],default='b'),'b')
    def test_old_invitation_accepted(self):
        state=dict(role='B',peer=None,lab=False,mine=b)
        with patch.dict(module,show=lambda *a:None),patch('builtins.input',side_effect=['bad',a,'ja']),patch.dict(module,guest=Mock()) as m:
            m['manage'](199,state)
            m['guest'].assert_called_once_with(199,action='pair',peer=a,confirm=code(b,a))
    def test_quickstart_confirmation(self):
        with patch.dict(module,run=lambda *args: self.fail('Write attempted'),inventory=lambda:(101,['lan0'],{'pool':0},{'local':0}),checkid=lambda n:None,template=lambda s:'offline'),patch('os.geteuid',return_value=0),patch('shutil.which',return_value='present'),patch('sys.stdin.isatty',return_value=True),patch('sys.argv',['install.sh','--join','--hostname','lake-host']),patch('builtins.input',return_value='Nein') as q:
            module['main']()
            self.assertEqual(q.call_count,1)
            self.assertIn('JA',q.call_args.args[0])
    def test_symmetric_and_complete(self):
        self.assertEqual(code(a,b),code(b,a))
        for s in [a.replace('relay','chat'),a.replace(ka,base64.b64encode(bytes([9])*32).decode()),a.replace('1'*32,'3'*32)]:
            self.assertNotEqual(code(a,b),code(s,b))
    def test_bad_cards(self):
        for s in [a+'\n',a+'|1',a.replace('51942','80'),a.replace('MC1','MC0'),a.replace(ka,'A'*43+'='),a.replace('relay','$(id)'),b[:-1]+'1',b.replace('2'*32,'g'*32),'abc','|'*600]:
            with self.assertRaises(ValueError):parse(s)
    def test_both_distinct(self):
        for s in [a,b.replace(kb,ka),b.replace('2'*32,'1'*32)]:
            with self.assertRaises(ValueError):code(a,s)
    def test_endpoint(self):
        for h in ['127.0.0.1','192.168.1.2','10.0.0.1','100.64.0.1','::1','224.0.0.1','172.17.0.5','0.0.0.0','1.2.3','host:51942','https://a.b.c','bad;code']:
            with self.assertRaises(ValueError):module['host'](h)
    def test_storage(self):
        with patch.dict(module,run=lambda *a:'header\nsmall dir active 1 2 32 99%\ngood lvmthin active 1 2 9000000 50%\nold dir inactive 0 0 0 0%'):
            self.assertEqual(list(module['storages']('rootdir')),['good'])
    def test_multi_bridge(self):
        with patch('builtins.input',return_value='lan1'):self.assertEqual(module['pick']('Test',['lan0','lan1']),'lan1')
        with patch('builtins.input',return_value=''):
            with self.assertRaises(stop):module['pick']('Test',['lan0','lan1'])
    def test_ip(self):
        st=module['static']
        self.assertEqual(st('192.168.7.20/24','192.168.7.1','192.168.7.2')[0],'ip=192.168.7.20/24,gw=192.168.7.1')
        for ip,gw in [('10.203.42.4/24','10.203.42.254'),('192.168.7.0/24','192.168.7.1'),('192.168.7.9/24','192.168.8.1'),('192.168.7.9/24','192.168.7.9')]:
            with self.assertRaises(stop):st(ip,gw,'192.168.7.2')
    def test_dhcp_failure(self):
        with patch.dict(module,inside=lambda *args,**opts:False),patch('time.sleep'):
            self.assertFalse(module['netwait'](101))
    def test_names(self):
        self.assertEqual(module['guestname'](123,False),'mesh-chat-x')
        self.assertEqual(module['guestname'](123,True),'mcx-lab-123')
        t='mcx-node-v1-'+'b'*32
        with patch.dict(module,run=lambda *args:'hostname: mesh-chat-x\nunprivileged: 1\ndescription: '+t+'%0A'):
            self.assertEqual(module['marker'](123,False)[1],t)
            with self.assertRaises(stop):module['marker'](123,True)
    def test_foreign_resume(self):
        with patch.dict(module,run=lambda *args:'hostname: mcx-node-101\nunprivileged: 1\n'):
            with self.assertRaises(stop):module['marker'](101,False)
    def test_cancel_before_write(self):
        def readonly(*args,**opts):
            self.fail('Write attempted')
        with patch.dict(module,run=readonly,inventory=lambda:(101,['lan0'],{'pool':0},{'local':0}),checkid=lambda n:None,template=lambda s:'offline'),patch('os.geteuid',return_value=0),patch('shutil.which',return_value='present'),patch('sys.stdin.isatty',return_value=True),patch('sys.argv',['install.sh','--install','--ct','101']),patch('builtins.input',side_effect=['','Nein']):
            module['main']()
if __name__=='__main__':unittest.main()
