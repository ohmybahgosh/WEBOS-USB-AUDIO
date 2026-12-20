// Every text the TV app shows is translated in each language of
// webos-app/src/i18n.js, with the same {placeholders}, every message the
// script prints for an action (or a start's result) comes out translated, and
// each translated changelog has this version, shaped like the English one.
//
//   node tests/check-i18n.js
'use strict';
var fs = require('fs');
var path = require('path');
var vm = require('vm');

var ROOT = path.join(__dirname, '..');
var SRC = path.join(ROOT, 'webos-app/src');
var app = fs.readFileSync(path.join(SRC, 'app.js'), 'utf8');
var html = fs.readFileSync(path.join(SRC, 'index.html'), 'utf8');
var sh = fs.readFileSync(path.join(ROOT, 'usb-audio.sh'), 'utf8');
var alsa = fs.readFileSync(path.join(ROOT, 'alsa/session.sh'), 'utf8');

var box = { window: {}, navigator: { language: 'en-US' }, document: {} };
box.window.localStorage = { getItem: function () { return null; }, setItem: function () {} };
vm.runInNewContext(fs.readFileSync(path.join(SRC, 'i18n.js'), 'utf8'), box);
var I = box.window.UA_I18N;
var bad = 0;

// The texts: every T('...') in app.js, and the page's own words
function unq(s) { return s.replace(/\\'/g, "'").replace(/\\n/g, '\n'); }
var used = {};
var m;
var lit = /\bT\(\s*'((?:[^'\\]|\\.)*)'/g;
while ((m = lit.exec(app))) { used[unq(m[1])] = 1; }
used['Auto ({lang})'] = 1;
html.replace(/<script[\s\S]*?<\/script>/g, '').replace(/>([^<>]+)</g, function (all, t) {
    t = t.trim();
    if (t && /[A-Za-z]/.test(t) && !/^(OK|BACK|USB Audio|usb-audio status|root@lgtv:~#|github\.com\/\S+)$/.test(t)) { used[t] = 1; }
    return all;
});
// A T() with a text that isn't a literal can't be checked
var dyn = app.match(/\bT\(\s*[^'\s)]/g);
if (dyn) { console.log('T() with a text that is not a literal: ' + dyn.length); bad++; }
var texts = Object.keys(used);

function ph(s) { return (s.match(/\{\w+\}/g) || []).sort().join(','); }
Object.keys(I.dicts).forEach(function (lang) {
    var d = I.dicts[lang];
    texts.forEach(function (t) {
        if (!Object.prototype.hasOwnProperty.call(d, t)) { console.log('missing ' + lang + ': ' + JSON.stringify(t)); bad++; }
        else if (ph(t) !== ph(d[t])) { console.log('placeholders differ ' + lang + ': ' + JSON.stringify(t)); bad++; }
        // Two spaces between sentences, as in English
        else if (/[.?!:]  \S/.test(t) && !/[.?!:»"]  \S/.test(d[t])) { console.log('one space between sentences ' + lang + ': ' + JSON.stringify(t)); bad++; }
    });
    Object.keys(d).forEach(function (t) { if (!used[t]) { console.log('unused ' + lang + ': ' + JSON.stringify(t)); bad++; } });
    console.log(lang + ': ' + texts.length + ' texts');
});

// The script's messages the app can show: the reasons (why), the commands
// section, and a start's result (last), with sample values for variables
var whyBody = sh.split('# ------------------------------------------------------------- the checks')[1].split('# ------------------------------------------------------------- owners')[0];
var body = whyBody + sh.split('cmd_output() {')[1].split('# ------------------------------------------------------------- updating this app')[0];
body += alsa.split('alsa_app_status() {')[0] + alsa.split('alsa_app_off() {')[1].split('if [ "$1" = reconcile ]')[0];
body += '\nsay "$DATA is a link, not a folder.  Nothing was changed."';
var sample = {
    '$FLAG': 'usbSoundOutput', '$DB': '/var/preferences/configd_factory_db.json', '$CLEAN': 'busy', '$_to': 'tv_speaker',
    '$DEV_NAME': 'USB Audio Device', '$DEV_FORMATS': 'S24_3LE', '$_side': 'left', '$(sound_get)': 'usb_speaker', '$DATA': '/var/lib/webosbrew/usb-audio',
    '$_left': 'app.tivibro.tv'
};
// Its one message with quotes inside a $( ): the owners left, one line
body = body.split('$(printf \'%s\' "$_left" | tr \'\\n\' \' \')').join('$_left');
var whys = {};
whyBody.replace(/\bsay "((?:[^"\\]|\\.)*)"/g, function (all, t) { whys[t] = 1; return all; });
var msgs = [];
var sre = /\b(say|die|last) "((?:[^"\\]|\\.)*)"/g;
while ((m = sre.exec(body))) {
    var s = m[2];
    if (/\$\(date\)|\$\(why|^\$[*1]$|^\$_\w+$|^ {2}- |^Usage:/.test(s)) { continue; }
    var isWhy = whys[s];
    Object.keys(sample).forEach(function (k) { s = s.split(k).join(sample[k]); });
    s = s.replace(/\\"/g, '"');
    if (/\$/.test(s)) { console.log('script message with an unknown variable: ' + JSON.stringify(s)); bad++; continue; }
    msgs.push(s);
    // A reason also shows as an item in a list
    if (isWhy) { msgs.push('  - ' + s); }
}
Object.keys(I.scripts).forEach(function (lang) {
    msgs.forEach(function (s) {
        if (I.scripts[lang].every(function (p) { return !p[0].test(s); })) { console.log('script message not translated ' + lang + ': ' + JSON.stringify(s)); bad++; }
    });
});
console.log(msgs.length + ' script messages');

// Each translated changelog has this version's section, with the same ###
// headings, the same number of items under each, and a bold summary on each
var gw = require(path.join(ROOT, 'webos-app', 'gen-whatsnew.js'));
var ver = (/^VERSION="(.*)"$/m.exec(sh) || [])[1];
var enMd = gw.section(path.join(ROOT, 'CHANGELOG.md'), ver);
['es', 'ru'].forEach(function (lang) {
    var md = gw.section(path.join(ROOT, 'docs', 'changelog.' + lang + '.md'), ver);
    if (!md) { console.log('docs/changelog.' + lang + '.md has no section for ' + ver); bad++; return; }
    if (gw.shape(md) !== gw.shape(enMd)) { console.log('changelog ' + lang + ' ' + ver + ' is shaped ' + gw.shape(md) + ', English is ' + gw.shape(enMd)); bad++; }
    md.split('\n').forEach(function (l) {
        if (/^- /.test(l) && !/^- \*\*[^*]+\*\*/.test(l)) { console.log('changelog ' + lang + ' item without a bold summary: ' + l.slice(0, 60)); bad++; }
    });
});
console.log('changelogs: ' + ver + ' in es and ru');
if (bad) { console.log(bad + ' problems'); process.exit(1); }
console.log('All translated.');
