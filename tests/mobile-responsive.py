"""Responsive browser smoke tests.
Run: python -m http.server 8767 (from the repository root)
Then: pip install playwright && python -m playwright install chromium
      python tests/mobile-responsive.py
Optional: VD_TEST_URL, VD_SCREENSHOT_DIR, CHROMIUM_PATH.
"""
from pathlib import Path
from playwright.sync_api import sync_playwright
import os
base_url=os.environ.get('VD_TEST_URL','http://127.0.0.1:8767/')
screenshots=os.environ.get('VD_SCREENSHOT_DIR')
def screenshot(page,name):
  if screenshots:
    output=Path(screenshots)
    output.mkdir(parents=True,exist_ok=True)
    page.screenshot(path=str(output/f'{name}.png'))
pages=['dashboard','reservations','calendar','customers','destinations','payments','email','automations','documents','policies','reports','staff','integrations','settings']
def expect_fit(page,label):
  result=page.evaluate("""()=>({w:innerWidth,root:document.documentElement.scrollWidth,body:document.body.scrollWidth})""")
  assert result['root']<=result['w']+1 and result['body']<=result['w']+1, f'{label}: {result}'
def navigate(page,name):
  page.evaluate("(x)=>location.hash=x",name)
  page.wait_for_function("(x)=>document.querySelector('.breadcrumb')?.textContent.includes(x)",arg={'dashboard':'Dashboard','reservations':'Reservations','calendar':'Calendar','customers':'Customers','destinations':'Destinations','payments':'Payments','email':'Email Center','automations':'Automations','documents':'Welcome letters','policies':'Terms & Policies','reports':'Reports','staff':'Employees & access','integrations':'Integrations','settings':'Settings'}[name])
  page.wait_for_timeout(50)
with sync_playwright() as p:
 b=p.chromium.launch(executable_path=os.environ.get('CHROMIUM_PATH') or None,headless=True,args=['--no-sandbox','--disable-dev-shm-usage'])
 for width in [320,390,430,768,1024,1440]:
  mobile=width<=900
  page=b.new_page(viewport={'width':width,'height':844 if mobile else 950},device_scale_factor=1,is_mobile=mobile,has_touch=mobile)
  # Production imagery not required to exercise layout. Skip outgoing network calls.
  page.route('https://**/*',lambda route:route.continue_() if route.request.url.startswith(base_url) else route.abort())
  errors=[];page.on('pageerror',lambda e:errors.append(str(e)))
  page.goto(base_url,wait_until='domcontentloaded')
  page.wait_for_selector('.topbar')
  for name in pages:
   navigate(page,name);expect_fit(page,f'{width} {name}')
   if width==390 and name in ['dashboard','reservations','calendar','email','destinations','settings']:screenshot(page,name)
   if mobile:
    assert page.locator('.mobile-nav').is_visible()
    if name=='reservations':
     assert page.locator('.table-wrap td').first.get_attribute('data-label')=='Reference / Guest'
    if name=='email':
     assert page.locator('#mobile-template').is_visible()
   else:
    assert not page.locator('.mobile-nav').is_visible()
  assert not errors,errors
  print('PASS all 14 pages at',width,'px')
  if width==390:
   page.locator('.mobile-nav [data-id="dashboard"]').click()
   page.locator('.mobile-nav [data-action="menu"]').click()
   assert page.locator('.sidebar').is_visible()
   assert page.locator('.main').evaluate('(el)=>el.inert')
   screenshot(page,'drawer')
   page.locator('.sidebar [data-id="calendar"]').click()
   assert not page.locator('.sidebar').is_visible()
   page.locator('.mobile-day').filter(has=page.locator('.day-dots')).first.click()
   assert page.locator('.agenda-event').count()>0
   page.locator('.agenda-event').first.click()
   assert page.locator('.tabs').is_visible()
   expect_fit(page,'reservation detail')
   screenshot(page,'detail')
   page.locator('.mobile-nav [data-id="reservations"]').click()
   page.locator('[data-action="new-res"]').first.click()
   assert page.locator('dialog[open]').is_visible()
   box=page.locator('dialog').bounding_box(); assert box['width']<=390 and box['height']<=844
   assert page.locator('.dialog-actions [type=submit]').is_visible()
   screenshot(page,'editor')
   page.locator('dialog [data-action="close"]').first.click()
   page.locator('.mobile-nav [data-id="destinations"]').click()
   page.locator('.destination [data-action="edit-package"]').first.click()
   page.locator('#photo-tabs [data-id="hotel"]').click()
   assert page.locator('.gallery-card').count()>0
   page.locator('#gallery').scroll_into_view_if_needed()
   screenshot(page,'gallery')
   page.locator('dialog [data-action="close"]').first.click()
   page.locator('.mobile-nav [data-id="email"]').click()
   selector=page.locator('#mobile-template')
   opts=selector.locator('option').all()
   selector.select_option(opts[-1].get_attribute('value'))
   assert page.locator('.email-preview-scroll').get_attribute('data-template')==opts[-1].get_attribute('value')
   navigate(page,'policies')
   page.locator('#mobile-policy').select_option('cookie-policy')
   assert page.locator('textarea[name=draft]').is_visible()
   page.locator('[data-account-toggle]').click();assert page.locator('#account-dropdown').is_visible()
   screenshot(page,'account')
   page.keyboard.press('Escape')
   assert not page.locator('#account-dropdown').is_visible()
   assert not errors,errors
   print('PASS mobile navigation, calendar events, full-screen forms, photos, template and policy selectors, account dropdown')
  page.close()
 b.close()
