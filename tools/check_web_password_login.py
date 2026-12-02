"""Browser regression against the published Echo Flutter bundle using a disposable account."""
import json, re, secrets, uuid
from playwright.sync_api import sync_playwright
SITE='https://echo-app-guide.lunarguide1.chatgpt.site'
with sync_playwright() as pw:
    browser=pw.chromium.launch(channel='chrome',headless=True,args=['--no-sandbox'])
    ctx=browser.new_context(viewport={'width':1100,'height':950})
    page=ctx.new_page()
    page.set_default_timeout(25000)
    email='echo-webcheck-'+uuid.uuid4().hex+'@example.com'
    password='Qa9.'+secrets.token_hex(15)
    state={}
    def response(resp):
        path=resp.url.split('?')[0]
        if '/api/v1/auth/' in path and resp.request.method=='POST':
            print(resp.request.method,path.rsplit('/api/v1/',1)[1],resp.status,flush=True)
            if resp.ok and ('/login/' in path or '/register/' in path):
                body=resp.json(); state.update(token=body['access'],uid=body['user']['id'])
    page.on('response',response)
    def button(name):
        return page.locator('flt-semantics[role=button]').filter(has_text=re.compile('^'+re.escape(name)+'
    def credentials():
        boxes=page.locator("flt-semantics input, flt-semantics textarea, [role=textbox]")
        if boxes.count() >= 2:
            boxes.first.click();page.keyboard.insert_text(email)
            boxes.nth(1).click();page.keyboard.insert_text(password)
        else:
            page.get_by_text('Email address',exact=True).last.click();page.keyboard.insert_text(email)
            page.keyboard.press('Tab');page.keyboard.insert_text(password)
    try:
        page.goto(SITE+'/app/',wait_until='domcontentloaded',timeout=120000)
        page.locator('flt-semantics-placeholder').evaluate('(e)=>e.click()',timeout=90000)
        print('Onboarding',flush=True)
        button('Skip').click()
        print('Selecting registration',flush=True)
        button('Create an account').click()
        print('Entering registration details',flush=True)
        credentials()
        button('Create account').click()
        button('Skip for now').click(timeout=120000)
        owner=state['uid']
        page.get_by_role('button',name=re.compile(r'^You\b')).first.click()
        button('Sign out').click()
        button('Confirm').click()
        button('Sign in').wait_for(timeout=120000)
        credentials()
        button('Sign in').click()
        page.get_by_role('button',name=re.compile(r'^You\b')).first.wait_for(timeout=120000)
        assert owner==state.get('uid')
        print('Website signup, logout and password re-entry verified for the same account.',flush=True)
    except Exception as e:
        # Record controls and HTTP outcomes only. Never record field values or tokens.
        print(type(e).__name__,str(e).split('Call log:')[0][:380],flush=True)
        print('Controls:',page.locator('flt-semantics').evaluate_all("items => items.map(x => [x.getAttribute('role'),(x.getAttribute('aria-label')||x.textContent||'').slice(0,50)]).filter(x=>x[0]||x[1]).slice(0,35)"),flush=True)
        raise SystemExit(1)
    finally:
        if state.get('token'):
            try:
                result=ctx.request.post(SITE+'/api/v1/auth/account/deactivate/',data={'password':password},
                    headers={'Authorization':'Bearer '+state['token']},timeout=90000)
                print('Disposable account cleanup',result.status,flush=True)
            except Exception: print('Disposable account cleanup could not be confirmed.',flush=True)
        browser.close()
)).or_(page.get_by_role('button',name=name,exact=True)).first
    def credentials():
        boxes=page.locator("flt-semantics input, flt-semantics textarea, [role=textbox]")
        if boxes.count() >= 2:
            boxes.first.click();page.keyboard.insert_text(email)
            boxes.nth(1).click();page.keyboard.insert_text(password)
        else:
            page.get_by_text('Email address',exact=True).last.click();page.keyboard.insert_text(email)
            page.keyboard.press('Tab');page.keyboard.insert_text(password)
    try:
        page.goto(SITE+'/app/',wait_until='domcontentloaded',timeout=120000)
        page.locator('flt-semantics-placeholder').evaluate('(e)=>e.click()',timeout=90000)
        print('Onboarding',flush=True)
        button('Skip').click()
        print('Selecting registration',flush=True)
        button('Create an account').click()
        print('Entering registration details',flush=True)
        credentials()
        button('Create account').click()
        button('Skip for now').click(timeout=120000)
        owner=state['uid']
        page.get_by_role('button',name=re.compile(r'^You\b')).first.click()
        button('Sign out').click()
        button('Confirm').click()
        button('Sign in').wait_for(timeout=120000)
        credentials()
        button('Sign in').click()
        page.get_by_role('button',name=re.compile(r'^You\b')).first.wait_for(timeout=120000)
        assert owner==state.get('uid')
        print('Website signup, logout and password re-entry verified for the same account.',flush=True)
    except Exception as e:
        # Record controls and HTTP outcomes only. Never record field values or tokens.
        print(type(e).__name__,str(e).split('Call log:')[0][:380],flush=True)
        print('Controls:',page.locator('flt-semantics').evaluate_all("items => items.map(x => [x.getAttribute('role'),(x.getAttribute('aria-label')||x.textContent||'').slice(0,50)]).filter(x=>x[0]||x[1]).slice(0,35)"),flush=True)
        raise SystemExit(1)
    finally:
        if state.get('token'):
            try:
                result=ctx.request.post(SITE+'/api/v1/auth/account/deactivate/',data={'password':password},
                    headers={'Authorization':'Bearer '+state['token']},timeout=90000)
                print('Disposable account cleanup',result.status,flush=True)
            except Exception: print('Disposable account cleanup could not be confirmed.',flush=True)
        browser.close()
