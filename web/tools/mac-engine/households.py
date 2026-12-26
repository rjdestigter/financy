import json,random,copy,datetime,uuid,sys
seed,count,out=int(sys.argv[1]),int(sys.argv[2]),sys.argv[3]
R=random.Random(seed)
demo=json.load(open(sys.argv[4]))
base={k:demo[k] for k in ('categories','payeeRules','settings','version','imports','items')}
base['imports']=[];base['payeeRules']=[];base['items']=[]
cats=[c['id'] for c in demo['categories']]
rule0={k:v for k,v in demo['rules'][5].items() if k not in('rises','bill','bills')}
tx0=[t for t in demo['transactions'] if 'ruleID' not in t and 'pairID' not in t and 'lines' not in t][0]
D=datetime.date
def U(): return str(uuid.UUID(int=R.getrandbits(128),version=4)).upper()
def dd(a,b): return D.fromordinal(R.randint(a.toordinal(),b.toordinal()))
def md(): return R.choice([{"day":{"_0":R.choice([1,5,15,28,29,30,31,R.randint(1,31)])}},{"last":{}},{"lastBusinessDay":{}}])
def sched(today):
  a=lambda:dd(today-datetime.timedelta(90),today+datetime.timedelta(400)).isoformat()
  r=R.choice([lambda:{"once":{"_0":dd(today-datetime.timedelta(8),today+datetime.timedelta(120)).isoformat()}},lambda:{"monthly":{"_0":md()}},lambda:{"monthly":{"_0":md()}},lambda:{"twiceMonthly":{"_0":md(),"_1":md()}},
   lambda:{"weekly":{"weeks":R.randint(1,5),"anchor":a()}},lambda:{"yearly":{"month":R.randint(1,12),"_1":md()}},lambda:{"dates":{"_0":[a() for _ in range(R.randint(1,5))]}},lambda:{"everyMonths":{"months":R.choice([2,3,4,6]),"anchor":a()}}])()
  end=R.choice([{"never":{}},{"never":{}},{"never":{}},{"on":{"_0":dd(today,today+datetime.timedelta(500)).isoformat()}},{"after":{"count":R.randint(1,40)}}])
  return {"recurrence":r,"shift":R.choice(["keep","before","after"]),"calendar":R.choice(["bank","payroll"]),"start":"2025-06-01","end":end}
def amt(hi=200000): return R.choice([R.randint(1,hi),R.randint(1,hi//100)*100])
def amount():
  k=R.random()
  if k<.7: return {"fixed":{"_0":amt()}}
  if k<.85:
    m=R.randint(1,12);n=R.randint(1,12)
    return {"seasonal":{"_0":[{"amount":amt(),"fromMonth":m,"toMonth":n},{"amount":amt(),"fromMonth":n%12+1,"toMonth":(m-2)%12+1}]}}
  return {"steps":{"_0":[{"amount":amt(),"from":"2025-01-01"},{"amount":amt(),"from":dd(D(2026,6,1),D(2027,12,1)).isoformat()}]}}
def household(i):
  today=dd(D(2026,8,1),D(2027,8,1)); h=copy.deepcopy(base); td=datetime.timedelta
  h['settings']={**h['settings'],'province':R.choice(["AB","ON","QC","BC","NS","NT"]),'extraDaysOff':[dd(today,today+td(200)).isoformat() for _ in range(R.choice([0,0,2]))]}
  A=[]
  def acc(kind,**k):
    a={'id':U(),'name':f"{kind.title()} {len(A)+1}",'kind':kind,'balanceDate':R.choice([today,today,today-td(1),today-td(R.randint(0,20))]).isoformat(),'includeInCash':True,**k}
    A.append(a);return a
  if R.random()<.92:
    for _ in range(R.choice([1,1,2])): acc('chequing',balance=R.randint(-50000,900000))
  for _ in range(R.choice([0,1,2])): 
    a=acc('savings',balance=R.randint(0,3000000),interestRate=R.choice([0,.0275,.0365,.01]))
    if R.random()<.25: a['registration']=R.choice(['tfsa','rrsp','lif'])
  if R.random()<.2: acc('cash',balance=R.randint(0,40000))
  for _ in range(R.choice([0,1,1,2])):
    a=acc('investment',balance=R.randint(0,2000000),interestRate=R.choice([0,.05,.06]))
    if R.random()<.7: a['registration']=R.choice(['tfsa','rrsp','rrif','fhsa','lira','lif'])
    if R.random()<.3: a['interestRateLow']=.02;a['interestRateHigh']=.081
  if R.random()<.3: acc('asset',balance=R.randint(100000,50000000),interestRate=R.choice([.03,-.15]))
  for _ in range(R.choice([0,0,1])): acc('loan',balance=-R.randint(0,900000))
  payers=[a for a in A if a['kind'] in('chequing','savings','cash','investment')] or [acc('chequing',balance=100000)]
  cards=[]
  for _ in range(R.choice([0,1,1,2,3])):
    c=acc('creditCard',balance=R.choice([0,-R.randint(0,500000),-R.randint(0,500000),R.randint(0,30000)]))
    if R.random()<.93:
      c['cardHabit']=R.choice([{"payAsYouGo":{"lagDays":R.choice([0,2,3,10])}},{"statementInFull":{"statementDay":R.randint(1,31),"dueDay":R.randint(1,31)}}])
    if R.random()<.95: c['paidFrom']=R.choice(payers+cards)['id']
    cards.append(c)
  rules=[]
  def occdate():return dd(today-td(8),today+td(100))
  movers=[a for a in A if a['kind']!='asset']
  for _ in range(R.randint(2,14)):
    r=copy.deepcopy(rule0); f=R.choice(movers); 
    r.update(id=U(),name=R.choice(["Rent","hydro","Phone","Gym","École","Netflix","Tuition"])+R.choice([""," A"," B"]),detail=R.choice(["","Some detail"]),accountID=f['id'],amount=amount(),schedule=sched(today),isEstimate=R.random()<.2,isActive=R.random()<.95,categoryID=R.choice(cats),matchText=[])
    r['direction']=R.choice(['income','expense','expense','transfer','transfer']) if f['kind']!='loan' else 'expense'
    r.pop('toAccountID',None)
    if r['direction']=='transfer':
      t=[a for a in A if a is not f and a['kind']!='asset']
      if t and R.random()<.95:r['toAccountID']=R.choice(t)['id']
      if R.random()<.15:r['wholeBalance']=True
      elif R.random()<.1:r['asNeeded']=True
    if R.random()<.2:r['rises']={"from":"2026-01-01",**({"rate":.04} if R.random()<.5 else {})}
    rules.append(r)
  h['rules']=rules; tx=[]
  def t(a,day,amount,**k):
    x={kk:v for kk,v in tx0.items() if kk not in('importHash','bankDescription','bankBalance')}
    x.update(id=U(),accountID=a,date=day.isoformat(),amount=amount,payee=R.choice(["Shop","Store"]),categoryID=R.choice(cats),isTransfer=False,**k); tx.append(x); return x
  # nominal dates to match, skip or move: guess likely days of the month
  def nominal(r):
    q=r['schedule']['recurrence'];k,v=list(q.items())[0]
    if k=='once':return D.fromisoformat(v['_0'])
    if k=='dates':return D.fromisoformat(R.choice(v['_0']))
    if k in('weekly','everyMonths') :
      a=D.fromisoformat(v['anchor']); 
      return a+td(7*v['weeks']*R.randint(0,8)) if k=='weekly' else a
    if k=='yearly':m,y=v['month'],2026+R.randint(0,1);x=v['_1']
    else:
      z=occdate();m,y=z.month,z.year;x=v[R.choice(['_0','_1'])] if k=='twiceMonthly' else v['_0']
    last=(D(y+(m==12),m%12+1,1)-td(1))
    if 'day' in x:return D(y,m,min(x['day']['_0'],last.day))
    while 'lastBusinessDay' in x and last.weekday()>4:last-=td(1)
    return last
  for r in rules:
    if R.random()<.4:
      r['skipped']=[nominal(r).isoformat() for _ in range(R.choice([1,1,2,3]))]
    if R.random()<.35 and not r.get('wholeBalance') and not r.get('asNeeded'):
      ms={}
      for _ in range(R.choice([1,2])): n=nominal(r);ms[n.isoformat()]=(max(today,n+td(R.randint(-10,20)))).isoformat()
      r['moved']=[{"from":k,"to":v} for k,v in ms.items()]
    if R.random()<.4:
      for _ in range(R.choice([1,1,2])):
        n=nominal(r)
        if n<=today+td(5): t(r['accountID'],min(n,today),(1 if r['direction']=='income' else -1)*amt(),ruleID=r['id'],fulfills=n.isoformat())
  for _ in range(R.randint(0,25)):
    t(R.choice(A)['id'],dd(today-td(45),today),R.choice([-1,-1,-1,1])*amt(20000))
  for c in cards:
    if R.random()<.5 and 'cardHabit' in c:
      if 'statementInFull' in c['cardHabit']:
        s=c['cardHabit']['statementInFull']['statementDay'];o=[]
        for z in R.sample(range(-1,4),2):
          m=(today.month-1+z);y=today.year+m//12;m=m%12+1;last=(D(y+(m==12),m%12+1,1)-td(1)).day
          cl=D(y,m,min(s,last));o.append({"statement":cl.isoformat(),"to":(cl+td(R.randint(0,30))).isoformat()})
        c['movedCardPayments']=o
      else:
        mine=[r for r in rules if r['accountID']==c['id'] and r['direction']=='expense']
        if mine:
          o=[]
          for _ in range(2):
            r=R.choice(mine);n=nominal(r);o.append({"rule":r['id'],"charge":n.isoformat(),"to":(max(n,today)+td(R.randint(0,30))).isoformat()})
          c['movedCardPayments']=[x for j,x in enumerate(o) if (x['rule'],x['charge']) not in [(y['rule'],y['charge']) for y in o[:j]]]
  if R.random()<.45:
    bd=today-td(R.randint(0,60)); bal=R.choice([R.randint(100,900000),R.randint(5000000,40000000)])
    a=acc('mortgage',balance=-bal);a['balanceDate']=bd.isoformat()
    pay=R.choice(payers)
    m=copy.deepcopy(demo['mortgage']);p=R.randint(100000,300000);tax=R.choice([0,25000])
    s=sched(today)
    while list(s['recurrence'])[0] in('once','dates','yearly') : s=sched(today)
    s['end']={"never":{}}
    m.update(accountID=a['id'],payFromAccountID=pay['id'],paymentRuleID=U(),balance=bal,balanceDate=bd.isoformat(),annualRate=R.choice([0,.0429,.031]),compounding=R.choice(['semiAnnual','monthly','daily']),paymentSchedule=s,
      payments=[{"amount":p,"from":"2022-06-01","id":U(),"note":"","taxPortion":tax}]+([{"amount":p+5000,"from":dd(today,today+td(200)).isoformat(),"id":U(),"note":"","taxPortion":tax+2000 if tax else 0}] if R.random()<.4 else []))
    m['extras']=[{"amount":amount(),"enabled":R.random()<.9,"id":U(),"matchText":[],"name":f"Extra {j}","schedule":sched(today)} for j in range(R.choice([0,1,2]))]
    m.pop('balanceKnown',None);m.pop('balanceInterest',None)
    fake={'schedule':s}
    for _ in range(R.choice([0,1,3])):
      n=nominal(fake)
      if n<=today: t(pay['id'],n,-p,ruleID=m['paymentRuleID'],fulfills=n.isoformat())
    for e in m['extras']:
      if R.random()<.4:
        n=nominal(e)
        if n<=today: t(pay['id'],n,-amt(),ruleID=e['id'],fulfills=n.isoformat())
    if R.random()<.4:
      o=bal+500000
      for z in range(5):
        x=t(a['id'],bd-td(30*(4-z)),p);o-=R.randint(10000,100000);x['bankBalance']=-o
    h['mortgage']=m
  h['accounts']=A;h['transactions']=tx
  return h,today
jobs=[]
for i in range(count):
  h,today=household(i);p=f"{out}/h{i}.json";json.dump(h,open(p,'w'))
  jobs.append({"file":p,"today":today.isoformat(),"months":R.choice([1,3,12,12,30]),"scenario":R.choice(["expected","conservative","optimistic"])})
json.dump(jobs,open(f"{out}/jobs.json",'w'))
