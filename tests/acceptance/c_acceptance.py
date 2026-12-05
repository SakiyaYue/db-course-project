"""C VIII–X real browser evidence. Uses isolated Test DB and synthetic faults only.

Run: conda activate db-crs-prj; python tests/acceptance/c_acceptance.py
Requires optional playwright package and local Edge. Never targets Work/source DB.
"""
import hashlib
import json
import logging
import os
from pathlib import Path
import sys
import threading
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT))
sys.path.insert(0, str(ROOT / "tests"))
os.environ['TEABAR_DB_NAME'] = 'TeabarDB_Phase2_Test'
from app import create_app
from app.dao.common import query
from app.errors import AppError
from playwright.sync_api import sync_playwright
from werkzeug.serving import make_server
from conftest import ACCOUNTS

OUT = ROOT / 'local-results/c-acceptance'
for folder in ('screenshots','database','logs','recordings'):
    (OUT / folder).mkdir(parents=True, exist_ok=True)


class Audit(logging.Handler):
    def __init__(self):
        super().__init__()
        self.events = []
    def emit(self, record):
        text = record.getMessage()
        if text.startswith('request '):
            row = json.loads(text[8:])
            # Whitelist structured fields; no URL query, password, cookie or payload logs.
            self.events.append({k: row.get(k) for k in ('request_id','operation','method','role','error_code','sql_number','status','result')})


def main():
    app = create_app()
    assert app.extensions['teabar_config'].db_name == 'TeabarDB_Phase2_Test'
    audit = Audit()
    app.logger.addHandler(audit)
    app.logger.propagate = False
    logging.getLogger('werkzeug').setLevel(logging.ERROR)
    db = app.extensions['teabar_db']
    conn = db.connect('c-acceptance-test')
    server = make_server('127.0.0.1', 0, app, threaded=True)
    thread = threading.Thread(target=server.serve_forever, daemon=True)
    thread.start()
    base = f'http://127.0.0.1:{server.server_port}'
    cases = []

    def stocks():
        return {r['ingredient_id']: r['stock'] for r in query(conn,'SELECT ingredient_id,stock FROM dbo.Ingredient')}
    def points():
        return query(conn,"SELECT points FROM dbo.Member WHERE member_id='M001'")[0]['points']
    def state():
        tables = ('SalesOrder','OrderItem','ItemSpec','ItemAddOn','OrderItemIngredient','Ingredient','Member','Product','DutyRoster','AddOn','WebOrderRequest')
        result = {}
        for table in tables:
            schema = 'teabar_auth' if table == 'WebOrderRequest' else 'dbo'
            # Only hashes/counts of rows are exported, never personal fields or tokens.
            rows = query(conn, f'SELECT * FROM {schema}.{table}')
            serialized = sorted(json.dumps(r,sort_keys=True,ensure_ascii=False,default=str) for r in rows)
            result[table] = {'rows':len(rows),'sha256':hashlib.sha256('\n'.join(serialized).encode()).hexdigest()}
        return result

    try:
        with sync_playwright() as pw:
            browser = pw.chromium.launch(channel='msedge',headless=True)
            context = browser.new_context(viewport={'width':1365,'height':950})
            page = context.new_page()
            page.on('dialog', lambda d: d.accept())
            errors = []
            page.on('pageerror', lambda e: errors.append(str(e)))
            last_audit = 0

            def record(case, role, feature, outcome, inputs, expected, before=None, after=None):
                nonlocal last_audit
                stem = f'{case}-{role}-{feature}-{outcome}'
                page.screenshot(path=str(OUT/'screenshots'/f'{stem}.png'),full_page=True)
                record = {'id':case,'role':role,'feature':feature,'input':inputs,'precondition':'Test phase 3 A; synthetic demo accounts',
                          'expected':expected,'actual':'PASS: assertions verified','database_before':before,'database_after':after,
                          'database_assertion':expected,
                          'request_ids':[r['request_id'] for r in audit.events[last_audit:] if r['operation'] != 'static'],
                          'screenshot':f'screenshots/{stem}.png','audit':'logs/00-all-requests-pass.json'}
                cases.append(record)
                last_audit = len(audit.events)

            def login(account):
                context.clear_cookies()
                page.goto(base+'/login')
                page.locator('[name=login_name]').fill(account)
                page.locator('[name=password]').fill(ACCOUNTS[account])
                with page.expect_navigation():
                    page.get_by_role('button',name='登录',exact=True).click()
                assert '/login' not in page.url

            def submit(path, data):
                # Bypass hidden buttons/native validation deliberately, preserving real CSRF.
                token = page.locator('[name=csrf_token]').first.input_value()
                with page.expect_navigation() as nav:
                    page.evaluate('''({path,data})=>{const f=document.createElement('form'); f.method='post';f.action=path;
                    for(const [k,v] of Object.entries(data)){const e=document.createElement('input');e.type='hidden';e.name=k;e.value=v;f.append(e)}
                    document.body.append(f);f.submit()}''', {'path':path,'data':dict(data,csrf_token=token)})
                return nav.value.status

            def order_ui():
                previous = {r['order_id'] for r in query(conn,'SELECT order_id FROM dbo.SalesOrder')}
                page.goto(base+'/orders/new')
                page.locator('.basket-product').select_option('P001')
                for select in page.locator('.basket-spec').all():
                    select.select_option(index=1)
                page.locator('.basket-addon').first.check()
                page.get_by_role('button',name='添加一件商品').click()
                page.locator('.basket-quantity').nth(1).fill('2')
                for select in page.locator('.basket-spec').all():
                    select.select_option(index=1)
                with page.expect_navigation():
                    page.locator('#submit-order').click()
                assert page.url.endswith('/my/orders')
                new = {r['order_id'] for r in query(conn,'SELECT order_id FROM dbo.SalesOrder')} - previous
                assert len(new)==1
                return new.pop()

            login('membera')
            assert page.get_by_role('heading',name='菜单',exact=True).count()==1
            record('N01','member','login-menu','pass',{'account':'membera'},'Successful login and real catalog')
            stock0, point0 = stocks(), points()
            oid = order_ui()
            page.goto(base+'/my/orders/'+oid)
            items = query(conn,'SELECT item_id,product_id,quantity,base_price_snapshot,unit_price,sub_amount FROM dbo.OrderItem WHERE order_id=?',oid)
            consumption = query(conn,'SELECT c.ingredient_id,SUM(c.amount) AS amount FROM dbo.OrderItemIngredient c JOIN dbo.OrderItem i ON i.item_id=c.item_id WHERE i.order_id=? GROUP BY c.ingredient_id',oid)
            addon_count = query(conn,'SELECT COUNT(*) AS n FROM dbo.ItemAddOn a JOIN dbo.OrderItem i ON i.item_id=a.item_id WHERE i.order_id=?',oid)[0]['n']
            assert len(items)==2 and addon_count>=1 and consumption
            delta = {r['ingredient_id']:r['amount'] for r in consumption}
            assert all(stocks()[k] == v for k,v in stock0.items())
            stored = {'order_id':oid,'items':items,'consumption':consumption,'stock_before':stock0,'stock_after':stocks(),'points_before':point0}
            stored['specs'] = query(conn,'SELECT s.item_id,s.spec_type,s.spec_id,s.spec_name_snapshot,s.price_delta_snapshot FROM dbo.ItemSpec s JOIN dbo.OrderItem i ON i.item_id=s.item_id WHERE i.order_id=?',oid)
            stored['addons'] = query(conn,'SELECT a.item_id,a.addon_id,a.addon_name_snapshot,a.price_snapshot FROM dbo.ItemAddOn a JOIN dbo.OrderItem i ON i.item_id=a.item_id WHERE i.order_id=?',oid)
            assert len(stored['specs']) == 6 and stored['addons']
            record('N02','member','multiorder-snapshots','pass',{'items':2,'quantities':[1,2],'addon':True},'Two lines and demand snapshots committed; payment preserved inventory',stock0,stocks())
            login('clerk1')
            page.goto(base+'/work/orders/'+oid)
            record('N03','clerk','work-detail','pass',{'order_id':oid},'Staff sees work order, specs, addon and consumption')
            for idx,status in enumerate(('制作中','待取餐','已完成'),4):
                page.goto(base+'/work/orders/'+oid)
                with page.expect_navigation():
                    page.get_by_role('button',name=f'推进到「{status}」',exact=True).click()
                actual = query(conn,'SELECT status,total_amount FROM dbo.SalesOrder WHERE order_id=?',oid)[0]
                assert actual['status']==status
                record(f'N{idx:02}','clerk','advance-'+str(idx),'pass',{'order_id':oid,'next_status':status},'Database status matches action')
            total = query(conn,'SELECT total_amount FROM dbo.SalesOrder WHERE order_id=?',oid)[0]['total_amount']
            assert points()==point0+int(total)
            assert all(stocks()[k] == v-delta.get(k,0) for k,v in stock0.items())
            stored['points_after_complete']=points()
            unchanged=state()
            assert submit('/work/orders/'+oid+'/advance',{'next_status':'已完成'})==409
            assert state()==unchanged
            record('F01','clerk','repeat-complete','rejected',{'order_id':oid},'409; no second points award',unchanged,state())

            login('membera')
            stock_refund=stocks()
            rid=order_ui()
            page.goto(base+'/my/orders/'+rid)
            with page.expect_navigation():
                page.get_by_role('button',name='退款',exact=True).click()
            assert stocks()==stock_refund
            assert query(conn,'SELECT status FROM dbo.SalesOrder WHERE order_id=?',rid)[0]['status']=='已取消'
            record('N07','member','refund','pass',{'order_id':rid},'Cancelled; exact stock restoration',stock_refund,stocks())
            unchanged=state()
            assert submit('/my/orders/'+rid+'/refund',{})==409
            assert state()==unchanged
            record('F02','member','repeat-refund','rejected',{'order_id':rid},'409; no second stock return',unchanged,state())
            (OUT/'database'/'N02-member-order-pass.json').write_text(json.dumps(stored,ensure_ascii=False,indent=2,default=str),encoding='utf-8')

            login('guestb')
            unchanged=state()
            response=page.goto(base+'/my/orders/'+oid)
            assert response.status==404
            record('F03','customer','other-order','rejected',{'order_id':oid},'404; other buyer order hidden',unchanged,state())
            assert submit('/my/orders/'+oid+'/refund',{})==403
            assert state()==unchanged
            record('F04','customer','other-refund','rejected',{'order_id':oid},'403; no database changes',unchanged,state())
            assert page.goto(base+'/work/orders').status==403
            record('F05','customer','staff-page','rejected',{},'403 even with direct URL')
            context.clear_cookies()
            page.goto(base+'/admin/maintenance')
            assert '/login' in page.url
            record('F06','anonymous','protected-page','rejected',{},'Redirect to login')

            login('clerk1')
            assert page.goto(base+'/admin/stock').status==200
            unchanged=state()
            baseline = stocks()['I001']
            reason = '浏览器盘点'
            assert submit('/admin/stock',{'ingredient_id':'I001','operation':'盘点','amount':str(baseline),'employee_id':'E002','reason':reason})==200
            assert state()==unchanged
            record('N08','clerk','stock-check','pass',{},'Physical count matches balance',unchanged,state())
            assert submit('/admin/maintenance/products',{'product_id':'P001','product_name':'test','base_price':'1','status':'在售'})==403
            assert state()==unchanged
            record('F08','clerk','price-write','rejected',{},'403; management write denied',unchanged,state())
            assert page.goto(base+'/admin/employees').status==403
            record('F09','clerk','salary-read','rejected',{},'403; no salary exposed')

            login('guesta')
            valid={'product_id':'P001','quantity':1,'specs':['S007','S004','S001'],'addons':[]}
            for case,feature,item in [('F10','missing-spec',dict(valid,specs=[])),('F11','invalid-spec',dict(valid,specs=['S007','S004','S999']))]:
                page.goto(base+'/orders/new'); unchanged=state()
                assert submit('/orders',{'items_json':json.dumps([item]),'payment_succeeded':'true'})==400
                assert state()==unchanged
                record(case,'customer',feature,'rejected',item,'400 with friendly message; all business state unchanged',unchanged,state())
            saved=stocks()
            try:
                query(conn,"UPDATE dbo.Ingredient SET stock=0 WHERE ingredient_id IN (SELECT ingredient_id FROM dbo.Recipe WHERE product_id='P001')")
                failed_id = order_ui()
                login('clerk1')
                path = '/work/orders/'+failed_id
                for status in ('制作中','待取餐'):
                    page.goto(base+path)
                    assert submit(path+'/advance',{'next_status':status})==200
                unchanged=state()
                assert submit(path+'/advance',{'next_status':'已完成'})==409
                assert state()==unchanged
                record('F12','clerk','stock-rollback','rejected',{'forced_stock':0},'409; completion rolled back',unchanged,state())
                login('guesta')
            finally:
                for key,value in saved.items():
                    query(conn,'UPDATE dbo.Ingredient SET stock=? WHERE ingredient_id=?',value,key)
            unchanged=state()
            assert page.goto(base+"/my/orders/x';DROP%20TABLE%20dbo.SalesOrder;--").status==404
            assert state()==unchanged
            record('F13','customer','sql-injection','rejected',{'input':'malformed order id with SQL fragment'},'404; no SQL fragment exposed, state unchanged',unchanged,state())

            login('manager1')
            page.goto(base+'/admin/maintenance/duty-rosters')
            employee=query(conn,"SELECT TOP(1) employee_id FROM dbo.Employee WHERE status=N'在职' ORDER BY employee_id")[0]['employee_id']
            unchanged=state()
            assert submit('/admin/maintenance/duty-rosters',{'duty_id':'C_BAD','employee_id':employee,'start_time':'2026-11-10T12:00:00','end_time':'2026-11-10T11:00:00'})==400
            assert state()==unchanged
            record('F14','manager','invalid-time','rejected',{},'Friendly time-range message; no schedule written',unchanged,state())
            page.goto(base+'/admin/maintenance/addons')
            assert submit('/admin/maintenance/addons',{'addon_id':'C_BAD','addon_name':'测试','price':'1','ingredient_id':'NOEXIST','extra_amount':'1','status':'可用'})==409
            assert state()==unchanged
            record('F15','manager','foreign-key','rejected',{'ingredient_id':'NOEXIST'},'Constraint conflict translated to friendly 409',unchanged,state())

            context.clear_cookies()
            # Controlled fault injection; do not stop the user's SQL Server.
            with patch.object(db,'connect',side_effect=AppError('database_unavailable','无法连接数据库，请稍后重试。',503,detail='SYNTHETIC_PRIVATE_DETAIL')):
                response=page.goto(base+'/menu')
                assert response.status==503 and 'SYNTHETIC_PRIVATE_DETAIL' not in page.content()
                record('F16','anonymous','database-offline','rejected',{'fault':'injected connection failure'},'Friendly 503, no diagnostics leak')
            assert not errors, errors
            browser.close()
        (OUT/'cases.json').write_text(json.dumps(cases,ensure_ascii=False,indent=2,default=str),encoding='utf-8')
        print(f'PASS: {len(cases)} browser evidence cases; zero page errors')
    finally:
        (OUT/'logs'/'00-all-requests-pass.json').write_text(json.dumps(audit.events,ensure_ascii=False,indent=2),encoding='utf-8')
        app.logger.removeHandler(audit)
        server.shutdown(); server.server_close(); thread.join(timeout=5)
        conn.close()


if __name__=='__main__':
    main()
