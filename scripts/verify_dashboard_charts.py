import asyncio, json, sys
from playwright.async_api import async_playwright, TimeoutError as PWTimeout

BASE = sys.argv[1] if len(sys.argv) > 1 else "http://localhost:3000"
OUT = sys.argv[2] if len(sys.argv) > 2 else "mails/audit_20261209/_after"
import os
os.makedirs(OUT, exist_ok=True)

async def login(page, email, password):
    await page.goto(BASE + "/fitter/login.html", wait_until="domcontentloaded", timeout=120000)
    await page.evaluate("localStorage.setItem('onboarding_completed','true')")
    await page.wait_for_selector("#emailInput", timeout=60000)
    await page.fill("#emailInput", email)
    await page.fill("#passwordInput", password)
    await page.click("#loginBtn")
    try:
        await page.wait_for_function("(t) => location.pathname.includes(t)", arg="/manager/", timeout=90000)
    except PWTimeout:
        if await page.locator("#otpScreen").is_visible():
            inputs = page.locator("[data-otp]")
            for i, ch in enumerate("959895"):
                await inputs.nth(i).fill(ch)
            await page.click("#otpBtn")
            await page.wait_for_function("(t) => location.pathname.includes(t)", arg="/manager/", timeout=90000)

async def main():
    result = {}
    async with async_playwright() as p:
        b = await p.chromium.launch(headless=True, args=["--disable-dev-shm-usage", "--force-color-profile=srgb"])
        ctx = await b.new_context(viewport={"width": 1600, "height": 900}, device_scale_factor=2, locale="en-IN", timezone_id="Asia/Kolkata")
        page = await ctx.new_page()
        errs = []
        page.on("pageerror", lambda e: errs.append(str(e)))
        page.on("console", lambda m: errs.append(m.text) if m.type == "error" else None)
        await login(page, "dxuser1.rimspl@gmail.com", "959895")
        await page.goto(BASE + "/manager/index.html", wait_until="domcontentloaded", timeout=120000)
        try:
            await page.wait_for_selector("#loadingOverlay", state="detached", timeout=90000)
        except PWTimeout:
            pass
        await page.wait_for_function(
            """() => { const h = document.querySelector('#foHealthValue'); const a = document.querySelector('#foActiveValue'); return h && a && h.textContent.trim() !== '-' && a.textContent.trim() !== '-'; }""",
            timeout=120000)
        await page.wait_for_timeout(4000)
        result["healthValue"] = (await page.locator("#foHealthValue").inner_text()).strip()
        result["healthChip"] = (await page.locator("#foHealthChip").inner_text()).strip()
        await page.screenshot(path=OUT + "/01_dashboard_kpis.png")
        await page.click('.tab-btn[data-tab="analytics"]')
        await page.wait_for_timeout(6000)
        try:
            await page.wait_for_function(
                "() => window.Chart && Chart.getChart && Chart.getChart('chartRubberPotential')",
                timeout=120000)
        except PWTimeout:
            pass
        await page.wait_for_timeout(2000)
        data = await page.evaluate(
            """() => {
              const ids = ['chartTyreLifeRunning','chartTyreLifeForecast','chartPressureWear','chartTyreLifeScrap','pressureFuelCostChart','chartRubberPotential','chartRubberMonthly'];
              const out = {};
              for (const id of ids) {
                const c = window.Chart && Chart.getChart ? Chart.getChart(id) : null;
                out[id] = c ? { labels: c.data.labels, datasets: c.data.datasets.map(d => ({label: d.label, data: d.data})) } : null;
              }
              return out;
            }""")
        result["charts"] = data
        for fid, name in [("chartTyreLifeRunning", "07_forecast.png"), ("chartTyreLifeScrap", "scrap.png")]:
            try:
                el = page.locator(f"#{fid}").first
                await el.scroll_into_view_if_needed()
                await page.wait_for_timeout(800)
                await el.screenshot(path=OUT + "/" + name)
            except Exception as e:
                result[f"shot_{fid}"] = str(e)[:120]
        await page.click('.tab-btn[data-tab="savings"]')
        await page.wait_for_timeout(2500)
        result["savingsTextHas4413277"] = "44,13,277" in (await page.locator("body").inner_text())
        await page.screenshot(path=OUT + "/06_savings.png")
        result["consoleErrors"] = errs[:10]
        await b.close()
    print(json.dumps(result, indent=1, default=str)[:8000])
    with open(OUT + "/verify_result.json", "w") as fh:
        json.dump(result, fh, indent=1, default=str)

asyncio.run(main())
