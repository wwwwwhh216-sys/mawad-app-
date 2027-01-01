import re,sqlite3
src=open('lib/data.dart').read()
def const(n): return re.search(r"const %s = '''(.*?)''';"%n,src,re.S)[1]
def block(a,b): return src[src.index(a):src.index(b)]
def stmts(chunk): return [x[0] or x[1] for x in re.findall(r"'''(.*?)'''|\"((?:CREATE|ALTER)[^\"]*)\"",chunk,re.S)]
v1=stmts(block('Future<void> createDb','Future<void> migrateDb'))
v2=stmts(block('Future<void> upgrade2','Future<void> upgrade3'))
v3=['ALTER TABLE '+c for c in re.findall(r'"((?:materials|invoice_lines) ADD[^"]*)"',src)]
v4=stmts(block('Future<void> upgrade4','Future<void> upgrade5'))
v5=stmts(block('Future<void> upgrade5','/// الإصدار 6'))
v6=stmts(block('const v6Sql','const lastBuySql'))
res=[]
def check(n,c): res.append(c); print('PASS' if c else 'FAIL',n)
db=sqlite3.connect(':memory:'); db.execute('PRAGMA foreign_keys=ON')
for q in v1+v2+v3+v4+v5: db.execute(q)
db.execute("INSERT INTO materials(name,unit,sale_price,cost,stock,opening,brand,model,specs) VALUES('tv','u',300,100,3000,5000,'LG','X','43')")
db.execute("INSERT INTO invoices(type,party,credit,total,date) VALUES('sale','a',1,600,'2026-01-01')")
db.execute("INSERT INTO invoice_lines(invoice_id,material_id,qty,price,cost,total) VALUES(1,1,2000,300,100,600)")
db.execute("INSERT INTO payments(type,party,amount,date) VALUES('sale','a',100,'2026-01-02')")
for q in v6: db.execute(q)
db.execute(const('lastBuySql'))
def strings(name):
    body=re.search(r"const %s = \[(.*?)\n\];"%name,src,re.S)[1]
    return [a or b or c for a,b,c in re.findall(r"'''(.*?)'''|\"(.*?)\"|'((?:[^'\\]|\\.)*)'",body,re.S)]
db.execute("INSERT INTO parties(name,phone) VALUES('a','077')")
db.execute("UPDATE materials SET name='tv (محذوفة 1)', archived=1")
for q in strings('v7Sql')+strings('v7Backfill'): db.execute(q)
check('v7: customer ids and phone backfilled', db.execute('select c.phone,i.party_id=c.id,p.party_id=c.id from customers c, invoices i, payments p').fetchone()==('077',1,1))
check('v7: historical material name kept without archive suffix', db.execute('select name,unit from invoice_lines').fetchone()==('tv','u'))
# الإصدار 8
for t in re.findall(r"'(\w+)'",block('const uuidTables','const materialLinksSql')): db.execute('ALTER TABLE %s ADD COLUMN uuid TEXT'%t)
db.execute('ALTER TABLE materials ADD COLUMN category_uuid TEXT'); db.execute('ALTER TABLE materials ADD COLUMN unit_uuid TEXT')
db.execute(re.search(r"materialLinksSql = '''(.*?)'''",src,re.S)[1])
for q in strings('v8Tables'): db.execute(q)
db.execute("UPDATE materials SET name='renamed'")
db.execute("UPDATE customers SET name='new a'")
check('v5->v6 schema applies, old rows kept', db.execute('select count(*),sum(stock) from materials').fetchone()==(1,3000) and db.execute('select brand,model,specs,last_buy from materials').fetchone()==('LG','X','43',100))
check('history query', db.execute(const('historySql')).fetchall()[0][:3]==(1,'sale',2000))
bal=lambda: sum(r[2] for r in db.execute(const('balancesSql'),('sale','sale')))
check('balances', bal()==500)
check('ledger by customer id after rename', sum(r[1] for r in db.execute(const('ledgerSql'),(1,1)))==500 and db.execute(const('balancesSql'),('sale','sale')).fetchone()[1]=='new a')
day=db.execute(const('daySql'),('sale',0,'')).fetchall()
rng=('0000-01-01','9999-12-31')
net=lambda: db.execute(const('cashNetSql')).fetchone()[0]
check('cash net: credit sale not cash, payment counted', net()==100)
db.execute("insert into invoices(type,party,credit,total,date) values('sale','',0,70,'x'),('purchase','',0,30,'x'),('sale','',0,5000,'x')")
db.execute("update invoices set cancelled=1 where total=5000")
db.execute("insert into payments(type,party,amount,date,cancelled) values('purchase','s',15,'x',0),('sale','a',999,'x',1)")
check('cash net: cash in minus cash out, cancelled ignored', net()==100+70-30-15)
db.execute("delete from invoices where total in (70,30,5000)"); db.execute("delete from payments where amount in (15,999)")
check('report: payments are not profit', db.execute(const('reportProfitSql'),rng).fetchone()[0]==400 and db.execute(const('reportPaymentsSql'),('sale',)+rng).fetchone()[0]==100)
db.execute("insert into invoices(type,party,party_id,credit,total,date) values('sale','a',1,1,999,'2026-01-03')")
check('report: manual debt is not a sale', db.execute(const('reportInvoicesSql'),('sale',)+rng).fetchone()==(600,600,1))
check('report: top materials query runs', db.execute(const('reportTopSql'),rng).fetchone()[3]==600)
db.execute('delete from invoices where total=999')
req=src and open('lib/backup.dart').read()
req=req[req.index('const requiredSchema'):req.index('class BackupInfo')]
pairs=re.findall(r"'(\w+)': \[([^\]]*)\]",req)
check('restore schema list matches real schema', len(pairs)>10 and all(set(re.findall(r"'(\w+)'",cols))<=set(r[1] for r in db.execute('pragma table_info(%s)'%tb)) for tb,cols in pairs))
check('day profit uses sale-time cost', day[0][6]==400)
db.execute('update materials set cost=999')
check('old profit unchanged after cost edit', db.execute(const('monthProfitSql')).fetchone()[2]==400 and db.execute(const('materialProfitSql')).fetchone()[2]==400)
db.execute('update invoices set cancelled=1')
check('cancelled excluded from reports', db.execute(const('daySql'),('sale',0,'')).fetchall()==[] and db.execute(const('monthProfitSql')).fetchall()==[] and bal()==-100)
try: db.execute('update materials set stock=-1'); check('negative stock rejected',False)
except sqlite3.IntegrityError: check('negative stock rejected',True)
# Python port of the replay in planCancel (NOT the Dart code itself)
import random
def avg(s,c,q,p): return p if s<=0 else (s*c+q*p+(s+q)//2)//(s+q)
def replay(base,ops,dropped):
    s,c=base
    for i,(kind,q,p) in enumerate(ops):
        if i in dropped: continue
        if kind=='buy': c=avg(s,c,q,p); s+=q
        else: s-=q
    return s,c
def run(seed):
    r=random.Random(seed); base=(10000,100); ops=[]; dead=set(); s,c=base
    for _ in range(40):
        x=r.random(); live=[i for i in range(len(ops)) if i not in dead]
        if x<0.4:
            q,p=r.randint(1,20000),r.randint(1,900); c=avg(s,c,q,p); s+=q; ops.append(('buy',q,p))
        elif x<0.75 and s>0:
            q=r.randint(1,s); s-=q; ops.append(('sale',q,0))
        elif live:
            i=r.choice(live); k,q,_=ops[i]
            ns=s+q if k=='sale' else s-q
            if ns<0: continue
            dead.add(i); s=ns; c=replay(base,ops,dead)[1]
        if replay(base,ops,dead)!=(s,c): return False
    return True
check('replay stays consistent over 2000 random histories (mirror)', all(run(i) for i in range(2000)))
ex=[('buy',10000,200),('sale',5000,0),('buy',15000,300)]
check('worked example: cancel first purchase gives 250 (mirror)', replay((10000,100),ex,{0})==(20000,250))
check('then cancel second purchase gives 100 (mirror)', replay((10000,100),ex,{0,2})==(5000,100))
print(sum(res),'/',len(res))
