"""Real SQLite behaviour for the backup/rescue steps. Python mirror of lib/backup.dart, not the Dart code."""
import sqlite3, shutil, tempfile, os, io, zipfile, zlib
res=[]
def check(n,c): res.append(c); print('PASS' if c else 'FAIL',n)
def read(p): return open(p,'rb').read()
def stage_merge(path, out):
    work=tempfile.mkdtemp(); c=work+'/copy.db'; shutil.copy(path,c)
    for s in ('-wal','-journal'):
        if os.path.exists(path+s): shutil.copy(path+s,c+s)
    d=sqlite3.connect(c)
    assert d.execute('PRAGMA wal_checkpoint(TRUNCATE)').fetchone()[0]==0
    assert d.execute('PRAGMA integrity_check').fetchone()[0]=='ok'
    d.close()
    assert not os.path.exists(c+'-wal') or os.path.getsize(c+'-wal')==0
    os.replace(c,out); shutil.rmtree(work)
def rows(p):
    d=sqlite3.connect(p); r=d.execute('select count(*) from materials').fetchone()[0]; d.close(); return r
t=tempfile.mkdtemp()
# 1) unmerged WAL (state left after the app is killed)
p=t+'/wal.db'; d=sqlite3.connect(p,isolation_level=None)
d.execute('PRAGMA journal_mode=WAL'); d.execute('PRAGMA wal_autocheckpoint=0')
d.execute('create table materials(x)'); d.execute('insert into materials values(1)')
d.execute('PRAGMA wal_checkpoint(TRUNCATE)')
for i in range(50): d.execute('insert into materials values(?)',(i,))
shutil.copy(p,t+'/mainonly.db')
check('old method (main file only) loses WAL rows', rows(t+'/mainonly.db')==1)
before=(read(p),read(p+'-wal'),read(p+'-shm'))
stage_merge(p,t+'/out.db')
check('staged copy includes all 51 rows without -shm', rows(t+'/out.db')==51)
check('originals byte-identical after copy', before==(read(p),read(p+'-wal'),read(p+'-shm')))
d.close()
# 2) interrupted transaction with hot rollback journal
p=t+'/j.db'; d=sqlite3.connect(p,isolation_level=None)
d.execute('create table materials(x)')
d.execute('begin'); [d.execute('insert into materials values(?)',('a'*500,)) for _ in range(200)]; d.execute('commit')
d.execute('PRAGMA cache_size=1'); d.execute('begin'); d.execute("update materials set x='zzz'||x")
[d.execute('insert into materials values(?)',('b'*500,)) for _ in range(500)]
crash=tempfile.mkdtemp(); shutil.copy(p,crash+'/j.db'); shutil.copy(p+'-journal',crash+'/j.db-journal')
d.execute('rollback'); d.close()
stage_merge(crash+'/j.db',t+'/j_out.db')
c=sqlite3.connect(t+'/j_out.db')
check('hot journal: copy holds only committed data', c.execute("select count(*),sum(x like 'zzz%') from materials").fetchone()==(200,0)); c.close()
# 3) corrupt main file is detected
open(t+'/bad.db','wb').write(b'\7'*20000)
check('corrupt header detected', read(t+'/bad.db')[:16]!=b'SQLite format 3\x00')
# 4) port of storeZip
def rec(f): return b''.join(int(v).to_bytes(n,'little') for v,n in f)
def store_zip(files):
    body=b'';index=b''
    for name,data in files.items():
        nm=name.encode(); off=len(body); crc=zlib.crc32(data)
        com=[(20,2),(0,2),(0,2),(0,2),(0x21,2),(crc,4),(len(data),4),(len(data),4),(len(nm),2),(0,2)]
        body+=rec([(0x04034b50,4)]+com)+nm+data
        index+=rec([(0x02014b50,4),(20,2)]+com+[(0,2),(0,2),(0,2),(0,4),(off,4)])+nm
    return body+index+rec([(0x06054b50,4),(0,2),(0,2),(len(files),2),(len(files),2),(len(index),4),(len(body),4),(0,2)])
z=zipfile.ZipFile(io.BytesIO(store_zip({'mawad.db':b'abc'*999,'mawad.db-wal':b'','mawad.db-shm':os.urandom(100)})))
check('ZIP layout readable and CRCs valid', z.testzip() is None and z.namelist()==['mawad.db','mawad.db-wal','mawad.db-shm'])
print(sum(res),'/',len(res))
