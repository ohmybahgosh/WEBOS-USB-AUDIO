"""Exercise the packaged app with a fake TV command bridge."""

import json
import os
from pathlib import Path

from playwright.sync_api import expect, sync_playwright


APP = Path(__file__).resolve().parents[1] / "webos-app/dist/index.html"
BRIDGE = """
window.commands = [];
window.UA_DEMO = function (args, cb) {
    var f = window.fixture;
    if (args === 'status --json') {
        cb(true, JSON.stringify({
            version: '1.3.0', state: f.power, lgSupported: true, copy: { supported: true },
            output: f.output || 'lg', outputChoice: f.choice, hook: f.alsa !== 'disabled',
            alsaCompatibility: { state: f.alsa, startup: !!f.startup }, soundOutput: 'external_arc',
            device: { present: f.connected !== false, name: 'Playback device',
                sixteenBit: !!f.bypass, formats: f.bypass ? 'S16_LE' : 'S24_3LE' }
        }));
        return;
    }
    if (args.indexOf('update-check') === 0) {
        cb(true, JSON.stringify({ current: '1.3.0', latest: '1.4.0', newer: true }));
        return;
    }
    window.commands.push(args);
    if (args.indexOf('output ') === 0) {
        f.choice = args.split(' ')[1];
        f.output = f.choice === 'copy' ? 'copy' : 'lg';
    }
    if (args.indexOf('on --alsa') === 0) {
        f.power = 'on';
        f.alsa = f.bypass ? 'disabled' : 'armed';
    }
    if (args === 'alsa-startup --accept-audio-restarts') { f.startup = true; }
    if (args === 'alsa-resume --accept-audio-restarts') { f.alsa = 'armed'; f.power = 'on'; }
    if (args === 'off --accept-audio-restarts' && f.failRestore) { cb(false, '', 'Restart uncertain'); return; }
    if (args.indexOf('off') === 0) {
        f.power = 'off';
        if (!f.incompleteRestore) { f.alsa = 'disabled'; }
    }
    cb(true, args === 'update-install' ? '{"state":"starting"}' : '');
};
"""


def open_app(browser, **settings):
    page = browser.new_page(viewport={"width": 1920, "height": 1080}, locale="en-US")
    page.on("pageerror", lambda error: errors.append(str(error)))
    fixture = dict(power="off", choice="alsa", alsa="disabled")
    fixture.update(settings)
    page.add_init_script("window.fixture = " + json.dumps(fixture) + ";\n" + BRIDGE)
    page.goto(APP.as_uri())
    expect(page.locator("#meta")).to_contain_text("1.3.0")
    page.locator('.tab[data-tab="sound"]').click()
    return page


def title(page, text):
    expect(page.locator("#overlay-title")).to_have_text(text)


def main(page):
    page.locator('[data-action="main"]').click()


def pick(page, index):
    page.locator("#output-row").click()
    page.locator("#output-options > div").nth(index).click()


def commands(page, *expected):
    assert page.evaluate("window.commands") == list(expected)


errors = []
with sync_playwright() as playwright:
    browser = playwright.chromium.launch(executable_path=os.environ.get("CHROME") or None)

    page = open_app(browser, choice="")
    page.locator("#output-row").click()
    expect(page.locator("#output-options > div").first).to_contain_text("Automatic")
    expect(page.locator("#output-options > div")).to_have_count(4)
    page.keyboard.press("ArrowDown")
    page.keyboard.press("ArrowDown")
    expect(page.locator("#output-options .sel")).to_have_text("Native LG with ALSA compatibility")
    page.keyboard.press("Enter")
    commands(page, "output alsa")
    page.keyboard.press("Escape")
    main(page)
    title(page, "Turn on experimental ALSA compatibility?")
    expect(page.locator("#overlay-body")).to_contain_text("restarts LG's audio services")
    page.keyboard.press("Escape")
    commands(page, "output alsa")
    main(page)
    page.keyboard.press("Enter")
    commands(page, "output alsa", "on --alsa --accept-audio-restarts")
    expect(page.locator("#facts")).to_contain_text("Armed")
    expect(page.locator("#facts")).not_to_contain_text("doesn't take 16-bit sound")
    expect(page.locator("#findings")).not_to_contain_text("stays silent")
    page.close()

    page = open_app(browser, bypass=True)
    main(page)
    page.keyboard.press("Enter")
    page.keyboard.press("Escape")
    expect(page.locator("#facts")).to_contain_text("Disabled")
    main(page)
    title(page, "Turn USB sound off?")
    page.keyboard.press("Enter")
    commands(page, "on --alsa --accept-audio-restarts", "off")
    page.close()

    page = open_app(browser, power="on", alsa="armed", connected=False)
    expect(page.locator("#facts")).to_contain_text("Armed")
    expect(page.locator("#facts")).to_contain_text("none plugged in")
    pick(page, 3)
    title(page, "Restore stock audio?")
    commands(page)
    page.keyboard.press("Enter")
    commands(page, "off --accept-audio-restarts", "output copy")
    page.close()

    page = open_app(browser, power="on", choice="lg", alsa="stale", failRestore=True)
    expect(page.locator("#headline")).to_have_text("Stale")
    expect(page.locator("#main-label")).to_have_text("Restore stock audio")
    expect(page.locator("#tog-main")).to_be_hidden()
    main(page)
    title(page, "Restore stock audio?")
    page.keyboard.press("Escape")
    pick(page, 1)
    page.keyboard.press("Enter")
    title(page, "Recovery needed")
    commands(page, "off --accept-audio-restarts")
    page.close()

    for incomplete in (True, False):
        page = open_app(browser, power="off", alsa="recovery-needed", incompleteRestore=incomplete)
        expect(page.locator("#headline")).to_have_text("Recovery needed")
        expect(page.locator("#main-label")).to_have_text("Restore stock audio")
        expect(page.locator("#tog-main")).to_be_hidden()
        main(page)
        title(page, "Restore stock audio?")
        page.keyboard.press("Escape")
        page.locator('.tab[data-tab="more"]').click()
        page.locator("#upd-row").click()
        title(page, "Restore stock audio?")
        page.keyboard.press("Enter")
        commands(page, "off --accept-audio-restarts")
        if incomplete:
            title(page, "Recovery needed")
        else:
            expect(page.locator("#main-label")).to_have_text("USB sound")
            assert page.locator("#tog-main").evaluate("(el) => el.style.display") == ""
            title(page, "Update to v1.4.0?")
            page.keyboard.press("Enter")
            commands(page, "off --accept-audio-restarts", "update-install")
        page.close()

    for index, choice, on_title in (
        (0, "auto", "Turn USB sound on?"),
        (1, "lg", "Turn USB sound on?"),
        (3, "copy", "Turn on speakers + USB?"),
    ):
        page = open_app(browser, choice="lg" if choice == "auto" else "")
        pick(page, index)
        page.keyboard.press("Enter")
        page.keyboard.press("Escape")
        main(page)
        title(page, on_title)
        page.keyboard.press("Enter")
        commands(page, "output " + choice, "on")
        page.close()
    page = open_app(browser, power="on", alsa="armed")
    page.locator('.tab[data-tab="more"]').click()
    page.locator("#alsa-startup-row").click()
    title(page, "Resume ALSA compatibility at startup?")
    page.keyboard.press("Escape")
    commands(page)
    page.locator("#alsa-startup-row").click()
    page.keyboard.press("Enter")
    commands(page, "alsa-startup --accept-audio-restarts")
    expect(page.locator("#alsa-startup-row")).to_be_hidden()
    page.close()

    page = open_app(browser, power="off", alsa="waiting", startup=True)
    expect(page.locator("#headline")).to_have_text("Waiting for USB")
    expect(page.locator("#main-label")).to_have_text("Restore stock audio")
    expect(page.locator("#use-label")).to_have_text("Resume ALSA compatibility")
    page.locator("#use-row").click()
    title(page, "Resume ALSA compatibility?")
    page.keyboard.press("Enter")
    commands(page, "alsa-resume --accept-audio-restarts")
    expect(page.locator("#facts")).to_contain_text("Armed")
    page.close()
    page = open_app(browser, power="off", alsa="working", startup=True)
    expect(page.locator("#headline")).to_have_text("Working on it…")
    expect(page.locator("#main-label")).to_have_text("Working on it…")
    expect(page.locator("#use-row")).to_be_hidden()
    expect(page.locator('[data-action="main"]')).to_have_class("btn disabled")
    commands(page)
    page.evaluate("window.fixture.alsa = 'armed'; window.fixture.power = 'on'; document.dispatchEvent(new Event('webOSRelaunch'))")
    expect(page.locator("#facts")).to_contain_text("Armed")
    expect(page.locator("#main-label")).to_have_text("USB sound")
    page.close()
    browser.close()

assert not errors, errors
print("12 packaged UI scenarios passed")
