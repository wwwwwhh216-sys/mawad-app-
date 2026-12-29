"""يشغّل نسخة الويب في Chromium وWebKit (محرك Safari) ويتأكد من القاعدة والبيانات.

بدون وسيط: يفحص build/web محلياً.
مع رابط:    python3 test/web_browser_test.py https://example.workers.dev/
"""
import functools
import http.server
import pathlib
import re
import shutil
import sys
import tempfile
import threading

from playwright.sync_api import sync_playwright

# مواد، فواتير، أقساط، عدد مرات الفتح المحفوظ في القاعدة، فحص السلامة، إصدار SQLite
EXPECTED = r'DEMO_DB_OK 5 4 4 loads={} integrity=ok sqlite=3\.\d+\.\d+'


def serve_build():
    """يخدم build/web على هذا الجهاز بنفس base href ويرجع (الرابط، الخادم)."""
    index = pathlib.Path('build/web/index.html').read_text(encoding='utf-8')
    base = re.search(r'<base href="([^"]*)"', index).group(1)
    root = tempfile.mkdtemp()
    shutil.copytree('build/web', root + base, dirs_exist_ok=True)
    handler = functools.partial(http.server.SimpleHTTPRequestHandler, directory=root)
    server = http.server.ThreadingHTTPServer(('127.0.0.1', 0), handler)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    return f'http://127.0.0.1:{server.server_port}{base}', server


def result(page, action):
    """يرجع (سطر DEMO_DB_، صفوف المواد والفواتير والأقساط كما طبعها التطبيق)."""
    rows = []

    def collect(message):
        if message.text.startswith('DEMO_ROWS '):
            rows.append(message.text)

    page.on('console', collect)
    with page.expect_console_message(lambda m: m.text.startswith('DEMO_DB_'), timeout=120000) as info:
        action()
    page.remove_listener('console', collect)
    return info.value.text, rows


def check_counts(name, rows):
    for table, count in (('materials', 5), ('invoices', 4), ('installments', 4)):
        found = [r for r in rows if r.startswith(f'DEMO_ROWS {table} ')]
        assert len(found) == 1, f'{name}: لا يوجد سطر {table}'
        assert found[0].startswith(f'DEMO_ROWS {table} {count} '), f'{name}: عدد {table} خطأ: {found[0][:60]}'


def main():
    server = None
    if len(sys.argv) > 1:
        url = sys.argv[1].rstrip('/') + '/'
    else:
        url, server = serve_build()

    with sync_playwright() as p:
        for name, options in (('chromium', {}), ('webkit', p.devices['iPhone 13'])):
            browser = getattr(p, name).launch()
            context = browser.new_context(**options)  # تخزين فارغ، كأنه زائر جديد
            page = context.new_page()
            page.on('console', lambda m: print(name, m.type, m.text))
            page.on('pageerror', lambda e: print(name, 'pageerror', e))

            for asset in ('sqlite3.wasm', 'sqflite_sw.js'):
                response = context.request.get(url + asset)
                assert response.status == 200, f'{asset}: HTTP {response.status}'
                if asset.endswith('.wasm'):
                    assert response.body()[:4] == b'\0asm', f'{asset}: ليس ملف wasm'

            first, first_rows = result(page, lambda: page.goto(url))
            assert re.fullmatch(EXPECTED.format(1), first), f'{name} أول فتح: {first}'
            check_counts(name, first_rows)
            page.wait_for_timeout(3000)  # مهلة لإكمال الحفظ في IndexedDB
            second, second_rows = result(page, page.reload)  # loads=2 يثبت أنها نفس القاعدة وليست مزروعة من جديد
            assert re.fullmatch(EXPECTED.format(2), second), f'{name} بعد التحديث: {second}'
            check_counts(name, second_rows)  # يكشف التكرار
            assert second_rows == first_rows, f'{name}: تغيرت صفوف البيانات بعد التحديث'
            print(name, 'PASS')
            browser.close()

    if server:
        server.shutdown()


if __name__ == '__main__':
    main()
