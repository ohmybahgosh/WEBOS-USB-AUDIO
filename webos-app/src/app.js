/*
 * WEBOS-USB-AUDIO TV app.
 *
 * A remote-friendly front end for usb-audio.sh, bundled in assets/.  Root
 * commands go through the Homebrew Channel's own root service
 * (luna://org.webosbrew.hbchannel.service/exec).  Plain ES5 for older webOS
 * browsers.  Same layout and remote handling as FW Block and LG-USB-2-ETH0.
 */
(function () {
    'use strict';

    var I18N = window.UA_I18N || null;
    var T = I18N ? I18N.T : function (t, v) { return v ? t.replace(/\{(\w+)\}/g, function (m, k) { return k in v ? v[k] : m; }) : t; };
    var TS = I18N ? I18N.TS : function (t) { return t; };

    var HBC_EXEC = 'luna://org.webosbrew.hbchannel.service/exec';
    var KEY = { LEFT: 37, UP: 38, RIGHT: 39, DOWN: 40, ENTER: 13, BACK: 461, ESC: 27, BACKSPACE: 8 };
    var appDir = decodeURIComponent(window.location.pathname).replace(/\/[^\/]*$/, '');
    var SCRIPT = appDir + '/assets/usb-audio.sh';
    var REPO = 'github.com/ohmybahgosh/WEBOS-USB-AUDIO';
    // Questions go to Discussions.  The old static QR code (help-qr.svg, made by scripts/make-qr.py) points
    // there too, and is shown only if qrcode.js didn't load.
    var HELP_URL = 'https://github.com/ohmybahgosh/WEBOS-USB-AUDIO/discussions';
    // The repo's issue forms.  A link can fill in their fields by id (tv, device, report), so a phone that scans
    // the QR code opens the form with this TV's details already there.  Nothing is sent until the user posts it.
    var ISSUE_NEW = 'https://github.com/ohmybahgosh/WEBOS-USB-AUDIO/issues/new';
    var TABS = ['sound', 'tune', 'test', 'more'];

    var state = null;
    var busy = false;
    var overlayMode = null;
    var onConfirm = null;
    var onClose = null;
    var tab = 'sound';
    var onTabs = false;
    var current = 0;

    function $(id) { return document.getElementById(id); }
    function esc(s) {
        return String(s === undefined || s === null ? '' : s)
            .replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;');
    }
    function shq(s) { return "'" + String(s).replace(/'/g, "'\\''") + "'"; }
    function p(html) { return '<p>' + html + '</p>'; }
    function pre(s) { return '<pre>' + esc(s) + '</pre>'; }
    // "OLED65C2PUA, webOS 25 (10.3.1), firmware 33.31.68", in English for GitHub
    function tvLine(s, model) {
        var rel = parseInt(s.webos, 10);
        var w = s.webos ? 'webOS ' + (rel >= 7 ? (rel + 15) + ' (' + s.webos + ')' : s.webos) : '';
        return [model, w, s.firmware ? 'firmware ' + s.firmware : ''].filter(function (x) { return x; }).join(', ');
    }
    function issueLink(template, title, fields) {
        var q = 'template=' + template + '&title=' + encodeURIComponent(title);
        Object.keys(fields).forEach(function (k) { if (fields[k]) { q += '&' + k + '=' + encodeURIComponent(fields[k]); } });
        return ISSUE_NEW + '?' + q;
    }
    // A QR code as SVG markup (qrcode.js, MIT, Kazuhiko Arase), or '' if it isn't loaded or the link is too long
    function qrSvg(text) {
        try {
            var q = window.qrcode(0, 'L');
            q.addData(text, 'Byte');
            q.make();
            return q.createSvgTag(4, 0);
        } catch (e) { return ''; }
    }

    // ------------------------------------------------------------------ luna

    var live = [];
    function luna(uri, params, cb) {
        if (typeof window.PalmServiceBridge === 'undefined') {
            cb({ returnValue: false, errorText: 'Not running on a webOS TV' });
            return;
        }
        // Kept referenced until it answers: webOS can otherwise throw away a
        // bridge (and its answer) during a slow call
        var bridge = new window.PalmServiceBridge();
        live.push(bridge);
        bridge.onservicecallback = function (msg) {
            var reply;
            try { reply = JSON.parse(msg); } catch (e) { reply = { returnValue: false, errorText: 'Unreadable reply' }; }
            var i = live.indexOf(bridge);
            if (i >= 0) { live.splice(i, 1); }
            bridge = null;
            cb(reply);
        };
        bridge.call(uri, JSON.stringify(params));
    }

    // Run the bundled script as root. cb(ok, stdout, stderr)
    function runScript(args, cb) {
        if (window.UA_DEMO) { window.UA_DEMO(args, cb); return; }
        luna(HBC_EXEC, { command: 'sh ' + shq(SCRIPT) + ' ' + args + ' 2>&1' }, function (r) {
            cb(r.returnValue !== false, r.stdoutString || '', r.errorText || r.stderrString || '');
        });
    }
    function parse(out) {
        var i = out.indexOf('{');
        try { return JSON.parse(out.slice(i)); } catch (e) { return null; }
    }

    // ------------------------------------------------------------------ words

    function pad(n) { return n < 10 ? '0' + n : String(n); }
    function ago(t) {
        var s = Math.max(0, Math.round(Date.now() / 1000 - t));
        if (s < 90) { return T('just now'); }
        if (s < 5400) { return T('{n} minutes ago', { n: Math.round(s / 60) }); }
        if (s < 129600) { return T('{n} hours ago', { n: Math.round(s / 3600) }); }
        return T('{n} days ago', { n: Math.round(s / 86400) });
    }
    // LG's names for its sound outputs, as its own menu shows them
    function outName(o) {
        var names = {
            tv_speaker: T('TV Speaker'),
            usb_speaker: T('USB Device'),
            external_arc: T('HDMI(ARC) Device'),
            tv_speaker_external_arc: T('TV Speaker + HDMI(ARC) Device'),
            external_optical: T('Optical Out Device'),
            tv_speaker_external_optical: T('TV Speaker + Optical Out Device'),
            bt_soundbar: T('Bluetooth Device'),
            tv_speaker_bluetooth: T('TV Speaker + Bluetooth Device'),
            tv_speaker_headphone: T('TV Speaker + Wired Headphones'),
            headphone: T('Wired Headphones'),
            soundbar: T('LG Sound Sync')
        };
        return names[o] || o || T('unknown');
    }
    function chName(c) {
        var n = +c;
        if (n === 1) { return T('mono'); }
        if (n === 2) { return T('stereo'); }
        return n ? T('{n} channels', { n: n }) : '';
    }
    function rateName(r) {
        var list = String(r || '').split(/[ ,]+/).filter(function (x) { return x; });
        if (!list.length) { return ''; }
        var top = Math.max.apply(null, list.map(Number));
        return (top % 1000 ? (top / 1000).toFixed(1) : top / 1000) + ' kHz';
    }
    function fmt(d) {
        return [rateName(d.rates), chName(d.channels)].filter(function (x) { return x; }).join(' ');
    }
    function ownerName(o) {
        return { 'org.ohmybahgosh.usbaudio': 'USB Audio', 'app.tivibro.tv': 'TiviBro', ssh: T('SSH') }[o] || o;
    }
    function why(f) {
        return {
            root: T('It isn\'t running as root.  Open the Homebrew Channel once, check it says the system is rooted, then come back.'),
            node: T('This TV has no node, which USB Audio needs to change configd\'s settings safely.'),
            audiod: T('This TV\'s sound daemon doesn\'t have LG\'s USB sound output.'),
            output: T('This TV\'s sound outputs don\'t include usb_speaker.'),
            kernel: T('This TV\'s kernel has no USB audio driver.'),
            list: T('configd didn\'t answer.  Try again in a minute.'),
            stock: T('configd didn\'t say which features LG turned on for this TV.'),
            profile: T('systemprofile didn\'t answer with the sound settings this needs.  Try again in a minute.')
        }[f] || f;
    }

    // ------------------------------------------------------------------ status

    function row(k, v, cls) {
        return '<tr><td>' + esc(k) + '</td><td' + (cls ? ' class="' + cls + '"' : '') + '>' + v + '</td></tr>';
    }

    function outputName(choice) {
        return { auto: T('Automatic'), lg: T('Native LG'), alsa: T('Native LG with ALSA compatibility'), copy: T('Speakers + USB') }[choice];
    }
    function alsaState(s) { return (s.alsaCompatibility || {}).state || 'disabled'; }
    function alsaPending(s) { return alsaState(s) !== 'disabled'; }
    function outputChoice(s) { return alsaPending(s) ? 'alsa' : (s.outputChoice || 'auto'); }
    function alsaLabel(s) {
        return {
            disabled: T('Disabled'), armed: T('Armed'), stale: T('Stale'), waiting: T('Waiting for USB'), working: T('Working on it…'), 'recovery-needed': T('Recovery needed')
        }[alsaState(s)];
    }

    function render(s) {
        state = s;
        var d = s.device || {};
        var on = s.state === 'on' || s.state === 'lg';
        var dot = 'dot-wait', head = '', headCls = '', sub = '';
        var copy = s.output === 'copy', cp = s.copy || {};
        var pending = alsaPending(s), armed = alsaState(s) === 'armed';
        var choosingAlsa = s.outputChoice === 'alsa' && !on;
        if (pending && !armed) {
            dot = 'dot-warn'; headCls = 'part'; head = alsaLabel(s);
            if (alsaState(s) === 'waiting') { sub = T('Connect the approved USB device, then choose Resume ALSA compatibility.'); }
            else if (alsaState(s) !== 'working') { sub = T('Choose Restore stock audio to finish recovery.'); }
        } else if (s.state === 'on' && copy) {
            dot = 'dot-ok'; headCls = 'lit';
            head = T('Speakers + USB');
            sub = d.present ? T('The TV\'s speakers keep playing, and {name} gets a copy of the sound.', { name: d.name }) :
                T('Plug in a USB headset, speaker or DAC.  It gets a copy of the TV\'s sound, and the speakers keep playing.');
            if (/^error/.test(cp.state || '')) { dot = 'dot-warn'; headCls = 'part'; }
        } else if (s.state === 'unavailable') {
            dot = 'dot-bad'; headCls = 'open';
            head = T('Not available on this TV');
            sub = why((s.fails || [])[0]);
        } else if (!on) {
            dot = 'dot-wait'; head = T('USB sound is off');
            sub = s.lgSupported === false ? T('LG\'s USB output isn\'t on this TV, but USB Audio can send a copy of the TV\'s sound to a USB device, with the speakers still playing.') :
                (copy ? T('Speakers + USB is chosen: the TV keeps its sound, and a USB device gets a copy.') :
                    T('This TV has LG\'s USB sound output, switched off.  Turn it on to use USB headsets, speakers and DACs.'));
        } else if (s.usbOutput && d.present) {
            dot = 'dot-ok'; headCls = 'lit';
            head = T('Sound goes to USB');
            sub = T('The TV\'s sound goes to {name}.', { name: d.name });
        } else if (d.present) {
            dot = 'dot-warn'; headCls = 'part';
            head = T('USB sound is on');
            sub = T('{name} is plugged in, but the sound goes to {out}.  Use it now, or pick it in LG\'s Sound Out menu.', { name: d.name, out: outName(s.soundOutput) });
        } else {
            dot = 'dot-ok'; headCls = 'lit';
            head = T('USB sound is on');
            sub = T('Plug in a USB headset, speaker or DAC.  The TV switches to it by itself.');
        }
        if (s.state === 'lg') { sub = T('LG turns it on for this TV already, so USB Audio has nothing to change.') + '  ' + sub; }
        $('dot').className = 'dot ' + dot;
        $('headline').textContent = head;
        $('headline').className = headCls;
        $('subline').textContent = sub;

        var f = '';
        if (s.state !== 'unavailable' && s.output) { f += row(T('Output'), esc(outputName(armed || choosingAlsa ? 'alsa' : s.output))); }
        if (pending || s.outputChoice === 'alsa') {
            f += row(T('ALSA compatibility'), esc(alsaLabel(s)), armed ? 'ok' : (pending ? 'warn' : 'dim'));
        }
        f += row(T('Sound Out'), esc(outName(s.soundOutput)), s.usbOutput ? 'ok' : '');
        if (copy && on) {
            f += row(T('Copy'), esc(copyState(cp)), /^playing/.test(cp.state || '') ? 'ok' : (/^error/.test(cp.state || '') ? 'warn' : 'dim'));
            if (d.present) {
                f += row(T('USB volume'), esc(cp.follow ? T('follows the TV volume') :
                    (cp.volume === null || cp.volume === undefined ? T('the device\'s own buttons') :
                        cp.volume + '%' + (cp.volumeKind === 'software' ? '  ·  ' + T('software') : ''))));
            }
        }
        if (d.present && copy) {
            f += row(T('USB device'), '<span class="dev">' + esc(d.name) + '<small>' + esc(fmt(d)) + (d.card ? '  ·  ' + esc(T('card {n}', { n: d.card })) : '') + '</small></span>');
        } else if (d.present) {
            f += row(T('USB device'), '<span class="dev">' + esc(d.name) + '<small>' + esc(fmt(d)) + (d.card ? '  ·  ' + esc(T('card {n}', { n: d.card })) : '') + '</small></span>');
            // The TV keeps the stream open while it's the Sound Out, even with nothing playing
            if (!pending && !choosingAlsa && d.sixteenBit === false) {
                f += row(T('Sound to it'), esc(T('No: it doesn\'t take 16-bit sound')), 'warn');
            } else if (!pending || armed) {
                f += row(T('Sound to it'), d.playing ? esc(T('Yes')) : esc(T('No, not the Sound Out')), d.playing ? 'ok' : 'dim');
            }
        } else if (on) {
            f += row(T('USB device'), esc(T('none plugged in')), 'dim');
        }
        if (s.state !== 'unavailable') {
            var starts = s.hook && (!pending || (s.alsaCompatibility || {}).startup);
            var at = s.state === 'lg' ? T('LG turns it on') : (starts ? T('Yes') : T('Off'));
            f += row(T('At every start'), esc(at), starts || s.state === 'lg' ? 'ok' : 'dim');
        }
        var owners = (s.owners || []).map(ownerName);
        if (owners.length) { f += row(T('Turned on by'), esc(owners.join(', '))); }
        if (s.lastApply && s.lastApply.time) {
            var good = /^on/.test(s.lastApply.result);
            f += row(T('Last start'), esc(ago(s.lastApply.time) + ': ' + (good ? T('turned on') : TS(s.lastApply.result))), good ? '' : 'warn');
        }
        $('facts').innerHTML = f;

        var tips = [];
        if (s.override === 'other') { tips.push(['', T('Another tool saved its own list of LG features in configd.  USB Audio leaves it alone.')]); }
        if (!pending && s.lastApply && s.lastApply.time && !/^on/.test(s.lastApply.result) && on) { tips.push(['', T('The last start didn\'t finish turning it on.  It tries again at the next start.')]); }
        if (copy && on) {
            if (/^error/.test(cp.state || '')) { tips.push(['', T('The copy stopped: {x}.  It tries again by itself.', { x: (cp.state || '').replace(/^error: */, '') })]); }
            if (cp.healed) { tips.push(['', T('The sound crackled, so USB Audio raised the delay to {ms} ms for this device.', { ms: cp.delay })]); }
            if (cp.follow) { tips.push(['tip', T('The remote sets the USB volume too: {s} dB for each step.', { s: cp.followStep || 2 })]); }
            else if (d.present && cp.volumeKind === 'software') { tips.push(['tip', T('This device has no volume control of its own, so USB Audio uses a software volume: set it here with ◀ ▶.')]); }
            else { tips.push(['tip', T('The USB volume is separate from the TV\'s: set it here with ◀ ▶, or let it follow the TV volume.')]); }
            if (!cp.feedFound) { tips.push(['tip', T('Silence?  Play something, then use Find the TV\'s sound.')]); }
        }
        if (!copy && !pending && !choosingAlsa && d.present && d.sixteenBit === false) {
            tips.push(['', T('{name} only takes {f}, and LG\'s USB output only sends 16-bit sound, so it stays silent there.  Speakers + USB plays to it: Output, below.', { name: d.name, f: d.formats })]);
        }
        if (on && !copy && s.usbOutput) { tips.push(['tip', T('Sound Mode and the equalizer show "Not Supported" on this output.  That\'s LG\'s, the same as on the OLED Flex.')]); }
        if (on && (!pending || armed) && !copy && d.present && !s.usbOutput) { tips.push(['tip', T('Greyed out in LG\'s menu?  It was plugged in before USB sound was on: unplug it and plug it in again, or use it now from here.')]); }
        if (on && !copy && !d.present) { tips.push(['tip', T('Unplugging goes back to the speakers you had before, by itself, soundbar included.')]); }
        if (s.state === 'off' && !copy && !pending && !choosingAlsa) { tips.push(['tip', T('Nothing is installed or replaced: it switches on a feature LG already built into this TV.')]); }
        if (s.state === 'off' && s.kernel === 'module') { tips.push(['tip', T('On this TV the USB audio driver is LG\'s own module.  Turning USB sound on loads it.')]); }
        // LG's release numbers: 10.x is webOS 25, 11.x is webOS 26
        var rel = parseInt(s.webos, 10);
        if (rel >= 11 && s.state !== 'unavailable') { tips.push(['', T('webOS {v} is newer than the TVs USB Audio has been tried on.  Its firmware has everything it needs.  Worked or not, a TV report on GitHub helps.', { v: rel + 15 })]); }
        $('findings').innerHTML = tips.map(function (t) { return '<li class="' + t[0] + '">' + esc(t[1]) + '</li>'; }).join('');
        $('status').className = 'card' + (tips.length + (f.match(/<tr>/g) || []).length > 7 ? ' compact' : '');

        $('meta').innerHTML = esc(s.webos ? 'webOS ' + s.webos : '') + (s.webos ? '  ·  ' : '') + 'v' + esc(s.version);
        renderRows(s);
    }

    function renderRows(s) {
        var on = s.state === 'on' || s.state === 'lg';
        var d = s.device || {};
        var pending = alsaPending(s), recover = pending && alsaState(s) !== 'armed';
        var waiting = alsaState(s) === 'waiting', workingAlsa = alsaState(s) === 'working';
        $('alsa-startup-row').style.display = alsaState(s) === 'armed' && !(s.alsaCompatibility || {}).startup ? '' : 'none';
        $('main-label').textContent = workingAlsa ? T('Working on it…') : (recover ? T('Restore stock audio') : T('USB sound'));
        $('tog-main').style.display = recover ? 'none' : '';
        $('tog-main').className = 'tog' + (on ? ' on' : '');
        var hint;
        if (s.state === 'unavailable') { hint = T('not available on this TV'); }
        else if (s.state === 'lg') { hint = T('LG turns it on for this TV'); }
        else if (on) { hint = T('on, and again at every start'); }
        else { hint = T('LG\'s own USB headset and speaker output'); }
        $('main-hint').textContent = hint;
        $('tog-main').parentNode.className = 'btn' + (workingAlsa || (!pending && (s.state === 'unavailable' || s.state === 'lg')) ? ' disabled' : '');

        var copy = s.output === 'copy', cp = s.copy || {};
        if (on && copy) { $('main-hint').textContent = T('speakers + USB, and again at every start'); }
        else if (!on && copy && s.state !== 'unavailable') { $('main-hint').textContent = T('a copy of the TV\'s sound for a USB device'); }
        if (pending) { $('main-hint').textContent = recover ? '' : T('ALSA compatibility is armed for this session'); }
        else if (!on && s.outputChoice === 'alsa') { $('main-hint').textContent = T('check USB compatibility and ask before restarting audio'); }
        $('output-row').style.display = !pending && (s.state === 'unavailable' || s.state === 'lg') ? 'none' : '';
        $('output-row').className = 'btn' + (workingAlsa ? ' disabled' : '');
        $('output-hint').textContent = outputName(outputChoice(s));
        $('use-row').style.display = copy || workingAlsa ? 'none' : '';
        document.querySelector('[data-action="where"]').style.display = copy ? 'none' : '';
        var showCopy = copy && on;
        $('vol-row').style.display = showCopy ? '' : 'none';
        $('delay-row').style.display = showCopy ? '' : 'none';
        $('feed-row').style.display = copy && s.state !== 'unavailable' ? '' : 'none';
        var volOk = d.present && cp.volumeControl && !cp.follow;
        $('vol-row').className = 'btn' + (volOk ? '' : ' disabled');
        $('vol-val').textContent = volOk ? '◀ ' + cp.volume + '% ▶' : '';
        $('vol-hint').textContent = !d.present ? T('plug in a USB headset, speaker or DAC') :
            (cp.follow ? T('follows the TV volume') : T('◀ ▶ to change, up to {cap}%', { cap: cp.volumeCap || 100 }));
        $('usbonly-row').style.display = showCopy ? '' : 'none';
        $('tog-usbonly').className = 'tog' + (cp.usbOnly ? ' on' : '');
        $('usbonly-hint').textContent = cp.usbOnly
            ? (cp.usbOnlyActive ? T('on: the TV\'s speakers are quiet; they come back when the USB device is unplugged') : T('on: the TV\'s speakers go quiet when a USB device is plugged in'))
            : T('off: the TV\'s own Sound Out keeps playing too');
        $('follow-row').style.display = showCopy ? '' : 'none';
        $('tog-follow').className = 'tog' + (cp.follow ? ' on' : '');
        $('follow-hint').textContent = cp.follow ? T('the remote sets the USB volume too') : T('off: the USB volume is set here');
        $('tune-tab').style.display = showCopy ? '' : 'none';
        if (!showCopy && tab === 'tune') { tab = 'sound'; current = 0; }
        renderTune(cp, d);
        $('delay-val').textContent = cp.delay ? '◀ ' + cp.delay + ' ms ▶' : '';
        $('delay-hint').textContent = T('◀ ▶ to line up the USB device with the picture');
        $('feed-hint').textContent = cp.feedFound ? T('using hw:{f}, found with sound playing', { f: cp.feed }) :
            T('using hw:{f}, a guess.  Play something, then press OK', { f: cp.feed || '?' });

        $('use-label').textContent = waiting ? T('Resume ALSA compatibility') : T('Use the USB device now');
        var useOk = d.present && (waiting || (on && !recover && !s.usbOutput));
        $('use-row').className = 'btn' + (useOk ? '' : ' disabled');
        $('use-hint').textContent = waiting ? (d.present ? '' : T('connect the approved USB device')) :
            (recover ? T('restore stock audio first') : (!on ? T('turn USB sound on first') :
            (!d.present ? T('plug in a USB headset, speaker or DAC') :
                (s.usbOutput ? T('the sound already goes to {name}', { name: d.name }) : T('switch Sound Out to {name}', { name: d.name })))));
        $('test-hint').textContent = T('a 3 second tone through {out}', { out: outName(s.soundOutput) });
        fitRows();
        if (upd) { updateHint(); }
    }

    // The Tune tab: the copier's sound settings, for the plugged-in device
    var EQS = ['flat', 'bass', 'treble', 'voice', 'cinema', 'music', 'loudness', 'custom'];
    function eqName(e) {
        return { flat: T('Flat'), bass: T('Bass'), treble: T('Treble'), voice: T('Clear voice'), cinema: T('Cinema'),
            music: T('Music'), loudness: T('Loudness'), custom: T('Custom') }[e] || T('Flat');
    }
    function balName(b) {
        b = b || 0;
        return b === 0 ? T('centre') : (b < 0 ? T('left {n}', { n: -b }) : T('right {n}', { n: b }));
    }
    function renderTune(cp, d) {
        var copier = !!cp.copier;
        var dev = d.present ? T('for {name}', { name: d.name }) : T('plug in a USB headset, speaker or DAC');
        ['eq', 'boost', 'balance', 'night'].forEach(function (r) {
            $(r + '-row').className = 'btn' + (copier && d.present ? '' : ' disabled');
        });
        $('eq-val').textContent = '◀ ' + eqName(cp.eq) + ' ▶';
        $('eq-hint').textContent = !copier ? T('needs the copier, which this app version doesn\'t have') :
            (cp.eq === 'custom' ? T('◀ ▶ presets, OK edits your own bands') : T('◀ ▶ presets, OK for your own bands') + '  ·  ' + dev);
        $('boost-val').textContent = '◀ +' + (cp.boost || 0) + ' dB ▶';
        $('boost-hint').textContent = T('for quiet devices; a limiter stops it ever clipping');
        $('balance-val').textContent = '◀ ' + balName(cp.balance) + ' ▶';
        $('balance-hint').textContent = T('◀ ▶ moves the sound left or right');
        $('tog-night').className = 'tog' + (cp.night ? ' on' : '');
        $('night-hint').textContent = cp.night ? T('on: quiet parts up, loud parts down') : T('off: the full range of the sound');
        $('chan-val').textContent = chanName(cp.channels);
        $('chan-hint').textContent = T('OK: stereo, left and right swapped, or mono');
        $('step-row').style.display = cp.follow ? '' : 'none';
        $('step-val').textContent = '◀ ' + (cp.followStep || 2) + ' dB ▶';
        $('step-hint').textContent = T('how far the USB volume moves for each press of the remote');
        $('cap-val').textContent = '◀ ' + (cp.volumeCap || 100) + '% ▶';
        $('cap-hint').textContent = T('the USB volume never goes past this');
        var q = cp.quality;
        $('quality-row').className = 'btn' + (q ? '' : ' disabled');
        $('quality-hint').textContent = q ? qualityLine(q) : T('shows here while the copier plays');
    }
    // "S32_LE 48000" -> "32-bit 48 kHz"
    function fmtName(x) {
        var m = /hw:\S+ (\S+) (\d+)/.exec(x || '');
        if (!m) { return x || '?'; }
        var bits = /S16/.test(m[1]) ? '16' : (/S24/.test(m[1]) ? '24' : '32');
        return T('{b}-bit {k} kHz', { b: bits, k: (m[2] / 1000).toFixed(m[2] % 1000 ? 1 : 0) });
    }
    function qualityLine(q) {
        return fmtName(q.in) + ' → ' + fmtName(q.out) + '  ·  ' + T('clocks matched within {p} ppm', { p: Math.round(Math.abs(q.ppm || 0)) });
    }

    function noRoot(err) {
        state = null;
        $('dot').className = 'dot dot-bad';
        $('headline').textContent = T('No root access');
        $('headline').className = 'open';
        $('subline').textContent = T('This app runs as root through the Homebrew Channel.  Open the Homebrew Channel once, check it says the system is rooted, then come back.');
        $('facts').innerHTML = err ? row(T('Error'), esc(err), 'bad') : '';
        $('findings').innerHTML = '';
    }

    function refresh(cb) {
        runScript('status --json', function (ok, out, err) {
            var s = ok ? parse(out) : null;
            if (s && s.version) { render(s); } else { noRoot(err || out); }
            if (cb) { cb(s); }
        });
    }

    // ------------------------------------------------------------------ overlay

    function overlay(mode, title, body, hint) {
        overlayMode = mode;
        $('overlay-title').textContent = title;
        $('overlay-body').innerHTML = body;
        $('overlay').className = 'overlay';
        // Long text (release notes, a report) scrolls with ▲ ▼
        var sc = scroller();
        if (sc) { sc.scrollTop = 0; sc.onscroll = function () { scrollMarks(sc); }; scrollMarks(sc); }
        $('overlay-hint').textContent = (sc && hint ? T('▲ ▼ scrolls.') + '  ' : '') + (hint || '');
    }
    // The part of the overlay that's taller than its box, if any
    function scroller() {
        var els = Array.prototype.slice.call($('overlay-body').querySelectorAll('.notes, pre'));
        for (var i = 0; i < els.length; i++) { if (els[i].scrollHeight > els[i].clientHeight + 4) { return els[i]; } }
        return null;
    }
    function scrollMarks(sc) {
        var below = sc.scrollTop + sc.clientHeight < sc.scrollHeight - 4;
        sc.className = sc.className.replace(/ ?(more-below|more-above)/g, '') + (below ? ' more-below' : '') + (sc.scrollTop > 4 ? ' more-above' : '');
    }
    function closeOverlay() {
        var after = onClose;
        overlayMode = null;
        onConfirm = null;
        onClose = null;
        $('overlay').className = 'overlay hidden';
        focusCurrent();
        if (after) { after(); }
    }
    function message(title, body, after) {
        overlay('message', title, body, T('Press OK or BACK to close.'));
        onClose = after || null;
    }
    function confirm(title, body, fn) {
        onConfirm = fn;
        overlay('confirm', title, body, T('Press OK to go ahead, or BACK to cancel.'));
    }
    function working(title) {
        overlay('busy', title, '<span class="spinner"></span>' + esc(T('Working on it…')), '');
    }
    function act(title, args, after) {
        busy = true;
        working(title);
        runScript(args, function (ok, out, err) {
            busy = false;
            refresh(function (s) {
                var text = TS((out || err || '').replace(/\s+$/, ''));
                if (after) { after(ok, text, s); return; }
                message(ok ? T('{title}: done', { title: title }) : T('{title}: something went wrong', { title: title }), text ? pre(text) : '');
            });
        });
    }

    var OUTPUTS = ['auto', 'lg', 'alsa', 'copy'];
    var outputIndex = 0;
    function focusOutput() {
        Array.prototype.forEach.call($('output-options').children, function (el, i) {
            el.className = i === outputIndex ? 'sel' : '';
            if (i === outputIndex) { el.focus(); }
        });
    }
    function chooseOutput(i) {
        var s = state || {}, to = OUTPUTS[i];
        closeOverlay();
        if (to === outputChoice(s)) { return; }
        if ((to === 'lg' || to === 'alsa') && !s.lgSupported) {
            message(T('Output'), p(esc(T('LG\'s USB output isn\'t available on this TV.'))));
            return;
        }
        if (to === 'copy' && !(s.copy || {}).supported) {
            message(T('Output'), p(esc(T('Speakers + USB isn\'t available on this TV: it shows no sound feed to copy.'))));
            return;
        }
        function save() { act(T('Switching'), 'output ' + to); }
        if (alsaPending(s)) { confirmAlsaOff(save); return; }
        if (to === 'alsa') {
            if (s.state === 'on' || (s.owners || []).length) {
                message(T('Output'), p(esc(T('Turn USB sound off before choosing ALSA compatibility.'))));
            } else { save(); }
            return;
        }
        confirm(to === 'copy' ? T('Switch to speakers + USB?') : (to === 'lg' ? T('Switch to LG\'s USB output?') : T('Use Automatic?')),
            to === 'copy' ?
                p(esc(T('The TV keeps playing through its own Sound Out, and the USB device gets a copy of the sound.  Its volume is set here, not with the remote, and it can be a little behind the picture: Audio delay lines it up.'))) +
                p(esc(T('LG\'s own USB output is switched off for this.'))) :
                p(esc(to === 'lg' ? T('The USB device becomes the TV\'s Sound Out when it\'s plugged in: the remote\'s volume and LG\'s lip sync work, and the speakers go quiet.') :
                    T('USB Audio chooses between Native LG and Speakers + USB.'))), save);
    }
    function outputChooser() {
        var s = state || {};
        var picked = outputChoice(s);
        outputIndex = Math.max(0, OUTPUTS.indexOf(picked));
        overlay('output', T('Output'), '<div class="pick" id="output-options">' + OUTPUTS.map(function (key) {
            return '<div tabindex="-1">' + esc(outputName(key)) + (key === picked ? '<small>' + esc(T('Selected')) + '</small>' : '') + '</div>';
        }).join('') + '</div>', T('▲ ▼ chooses an output.  OK selects it, BACK cancels.'));
        Array.prototype.forEach.call($('output-options').children, function (el, i) {
            el.addEventListener('click', function (e) { e.stopPropagation(); chooseOutput(i); });
        });
        focusOutput();
    }
    function confirmAlsaOff(after) {
        if (state && alsaState(state) === 'working') { return; }
        confirm(T('Restore stock audio?'),
            p(esc(T('Turning off ALSA compatibility may restart LG\'s audio services and briefly interrupt sound.'))),
            function () {
                act(T('Restoring stock audio'), 'off --accept-audio-restarts', function (ok, text, s) {
                    if (ok && s && !alsaPending(s) && after) { after(); return; }
                    if (ok && s && !alsaPending(s)) { message(T('Stock audio restored'), text ? pre(text) : ''); return; }
                    message(T('Recovery needed'), p(esc(T('Finish restoring stock audio before switching outputs or updating.'))) + (text ? pre(text) : ''));
                });
            });
    }

    // ------------------------------------------------------------------ actions

    function menuPath() {
        return '<div class="path">' + [T('Settings'), T('Sound'), T('Sound Out'), T('Use Wired Speaker'), '<b>' + esc(T('USB Device')) + '</b>']
            .map(function (x, i) { return i < 4 ? esc(x) : x; }).join('<i>›</i>') + '</div>';
    }

    function tone(side) {
        var s = state || {};
        var to = outName(s.soundOutput);
        busy = true;
        working(T('Playing a test tone'));
        runScript('test' + (side ? ' ' + side : ''), function (ok, out) {
            busy = false;
            if (!ok) { message(T('Test sound: something went wrong'), pre(out)); return; }
            var where = side === 'left' ? T('only in the left ear or speaker') : (side === 'right' ? T('only in the right ear or speaker') : T('in both ears or speakers'));
            message(T('Did you hear it?'),
                p(esc(T('A 3 second tone played through {out}.  You should have heard it {where}.', { out: to, where: where }))) +
                (s.usbOutput ? '' : p(esc(T('The sound isn\'t going to the USB device right now, so it played through {out}.  Use the USB device first to test it.', { out: to })))) +
                p(esc(T('Nothing?  Check the volume, then try the device in a computer to see that it works.'))));
        });
    }

    // The copier's state, from "playing card=2 feed=0,13 ...", "waiting" or "error: ..."
    function copyState(cp) {
        var st = cp.state || '';
        if (/^playing/.test(st)) { return T('playing, from feed hw:{f}', { f: cp.feed }); }
        if (/^waiting/.test(st)) { return T('waiting for a USB device'); }
        if (/^error/.test(st)) { return T('stopped: {x}', { x: st.replace(/^error: */, '') }); }
        return T('starting');
    }

    function chanName(c) {
        return c === 'swap' ? T('swapped') : (c === 'mono' ? T('mono') : T('stereo'));
    }

    // LEFT and RIGHT on the volume and delay rows; the script gets the last value
    var pend = {}, pendTimer = null;
    function adjust(name) {
        return function (dir) {
            var s = state || {}, cp = s.copy || {}, d = s.device || {};
            if (name === 'vol') {
                if (!d.present || !cp.volumeControl) { return; }
                var v = (pend.vol !== undefined ? pend.vol : cp.volume) + dir * 5;
                v = Math.max(0, Math.min(cp.volumeCap || 100, v));
                pend.vol = v; cp.volume = v;
                $('vol-val').textContent = '◀ ' + v + '% ▶';
            } else if (name === 'delay') {
                var ms = (pend.delay !== undefined ? pend.delay : cp.delay) + dir * 20;
                ms = Math.max(20, Math.min(1000, ms));
                pend.delay = ms; cp.delay = ms;
                $('delay-val').textContent = '◀ ' + ms + ' ms ▶';
            } else if (name === 'eq') {
                if (!d.present || !cp.copier) { return; }
                // Custom is in the list only when there are bands to go back to
                var el = EQS.filter(function (e) { return e !== 'custom' || cp.eq === 'custom'; });
                var ei = el.indexOf(pend.eq !== undefined ? pend.eq : (cp.eq || 'flat'));
                pend.eq = el[(ei + dir + el.length) % el.length];
                $('eq-val').textContent = '◀ ' + eqName(pend.eq) + ' ▶';
            } else if (name === 'boost') {
                if (!d.present || !cp.copier) { return; }
                var b = Math.max(0, Math.min(12, (pend.boost !== undefined ? pend.boost : (cp.boost || 0)) + dir));
                pend.boost = b; cp.boost = b;
                $('boost-val').textContent = '◀ +' + b + ' dB ▶';
            } else if (name === 'balance') {
                if (!d.present || !cp.copier) { return; }
                var bl = Math.max(-100, Math.min(100, (pend.balance !== undefined ? pend.balance : (cp.balance || 0)) + dir * 10));
                pend.balance = bl; cp.balance = bl;
                $('balance-val').textContent = '◀ ' + balName(bl) + ' ▶';
            } else if (name === 'step') {
                var st = Math.max(1, Math.min(6, (pend.step !== undefined ? pend.step : (cp.followStep || 2)) + dir));
                pend.step = st; cp.followStep = st;
                $('step-val').textContent = '◀ ' + st + ' dB ▶';
            } else if (name === 'cap') {
                var cv = Math.max(5, Math.min(100, (pend.cap !== undefined ? pend.cap : (cp.volumeCap || 100)) + dir * 5));
                pend.cap = cv; cp.volumeCap = cv;
                $('cap-val').textContent = '◀ ' + cv + '% ▶';
            }
            clearTimeout(pendTimer);
            pendTimer = setTimeout(function () {
                var cmds = [];
                if (pend.vol !== undefined) { cmds.push('volume ' + pend.vol); }
                if (pend.delay !== undefined) { cmds.push('set delay ' + pend.delay); }
                if (pend.eq !== undefined) { cmds.push('set eq ' + pend.eq); }
                if (pend.boost !== undefined) { cmds.push('set boost ' + pend.boost); }
                if (pend.balance !== undefined) { cmds.push('set balance ' + pend.balance); }
                if (pend.step !== undefined) { cmds.push('set followstep ' + pend.step); }
                if (pend.cap !== undefined) { cmds.push('set volcap ' + pend.cap); }
                pend = {};
                (function next() {
                    var c = cmds.shift();
                    if (!c) { refresh(); return; }
                    runScript(c, function () { next(); });
                }());
            }, 700);
        };
    }
    var adjusters = { vol: adjust('vol'), delay: adjust('delay'), eq: adjust('eq'), boost: adjust('boost'),
        balance: adjust('balance'), step: adjust('step'), cap: adjust('cap') };

    // The custom equalizer: five bands, ◀ ▶ each, saved as the device's bands
    var BANDS = [['LS', 60, 0.7, '60 Hz'], ['PK', 250, 1, '250 Hz'], ['PK', 1000, 1, '1 kHz'], ['PK', 4000, 1, '4 kHz'], ['HS', 12000, 0.7, '12 kHz']];
    var eqEdit = null;
    function eqDraw() {
        var h = '<table class="eqtab">';
        BANDS.forEach(function (b, i) {
            var g = eqEdit.gains[i];
            h += '<tr class="' + (i === eqEdit.row ? 'sel' : '') + '"><td>' + esc(b[3]) + '</td><td class="adj">◀ ' + (g > 0 ? '+' : '') + g + ' dB ▶</td></tr>';
        });
        $('overlay-body').innerHTML = h + '</table>';
    }
    function eqOpen() {
        var s = state || {}, cp = s.copy || {}, d = s.device || {};
        if (!d.present || !cp.copier) { return; }
        eqEdit = { row: 0, gains: [0, 0, 0, 0, 0] };
        (cp.bands || '').split(',').forEach(function (x) {
            var p = x.split(':');
            BANDS.forEach(function (b, i) { if (+p[1] === b[1]) { eqEdit.gains[i] = Math.round(+p[2]); } });
        });
        overlay('eq', T('Your own equalizer'), '', T('▲ ▼ picks a band, ◀ ▶ sets it, OK saves, BACK cancels.'));
        eqDraw();
    }
    function eqKey(k) {
        if (k === KEY.UP) { eqEdit.row = Math.max(0, eqEdit.row - 1); }
        else if (k === KEY.DOWN) { eqEdit.row = Math.min(BANDS.length - 1, eqEdit.row + 1); }
        else if (k === KEY.LEFT || k === KEY.RIGHT) {
            eqEdit.gains[eqEdit.row] = Math.max(-12, Math.min(12, eqEdit.gains[eqEdit.row] + (k === KEY.LEFT ? -1 : 1)));
        } else if (k === KEY.ENTER) {
            var bands = BANDS.map(function (b, i) { return b[0] + ':' + b[1] + ':' + eqEdit.gains[i] + ':' + b[2]; }).join(',');
            eqEdit = null;
            closeOverlay();
            act(T('Saving'), 'set bands ' + bands, function (ok, text) { if (ok) { closeOverlay(); } else { message(T('Something went wrong'), pre(text)); } });
            return;
        } else if (isBack(k)) { eqEdit = null; closeOverlay(); return; }
        eqDraw();
    }

    var actions = {
        main: function () {
            var s = state;
            if (s && alsaPending(s)) { confirmAlsaOff(); return; }
            if (!s || s.state === 'unavailable') {
                message(T('Not available on this TV'), p(esc(why(((s && s.fails) || [])[0]))));
                return;
            }
            if (s.state === 'lg') {
                message(T('LG turns it on for this TV'), p(esc(T('This TV already has USB sound from LG, so there\'s nothing to switch.'))));
                return;
            }
            if (s.state === 'on') {
                var others = (s.owners || []).filter(function (o) { return o !== 'org.ohmybahgosh.usbaudio' && o !== 'ssh'; });
                confirm(T('Turn USB sound off?'),
                    (s.usbOutput ? p(esc(T('The sound goes back to {out} first, so nothing goes quiet.', { out: outName(s.prevOutput || 'tv_speaker') }))) : '') +
                    (others.length ? p(esc(T('{who} also uses it, so it stays on until {who} turns it off too.', { who: others.map(ownerName).join(', ') }))) :
                        p(esc(s.output === 'copy' ? T('The copy stops, and the TV is back to how LG ships it.') : T('USB Device leaves LG\'s Sound Out menu, and the TV is back to how LG ships it.')))),
                    function () { act(T('Turning USB sound off'), 'off'); });
                return;
            }
            if (s.outputChoice === 'alsa') {
                confirm(T('Turn on experimental ALSA compatibility?'),
                    p(esc(T('The app checks the connected USB device.  If Native LG already supports it, audio services stay running.'))) +
                    p(esc(T('If the device needs conversion, the app restarts LG\'s audio services.  Sound may stop briefly.  Native playback uses one Sound Out.'))),
                    function () { act(T('Turning USB sound on'), 'on --alsa --accept-audio-restarts'); });
                return;
            }
            if (s.output === 'copy') {
                confirm(T('Turn on speakers + USB?'),
                    p(esc(T('The TV keeps playing through its own speakers, and a USB headset, speaker or DAC gets a copy of the sound.  Nothing is installed or replaced.'))) +
                    p(esc(T('The USB volume starts at 30% and is set on this screen, not with the remote.'))) +
                    p(esc(T('Undo: turn it off here, or remove the app.'))),
                    function () { act(T('Turning USB sound on'), 'on'); });
                return;
            }
            confirm(T('Turn USB sound on?'),
                p(esc(T('This switches on the USB headset and speaker output LG built into webOS.  Nothing is installed or replaced, and nothing playing stops.'))) +
                p(esc(T('Then USB Device is in LG\'s menu:'))) + menuPath() +
                p(esc(T('Undo: turn it off here, or remove the app.'))),
                function () { act(T('Turning USB sound on'), 'on'); });
        },
        use: function () {
            var s = state || {}, d = s.device || {};
            if (alsaState(s) === 'waiting') {
                confirm(T('Resume ALSA compatibility?'),
                    p(esc(T('With the approved USB device connected, the app can restart LG\'s audio services to resume compatibility.'))),
                    function () { act(T('Resume ALSA compatibility'), 'alsa-resume --accept-audio-restarts'); });
                return;
            }
            if (alsaPending(s) && alsaState(s) !== 'armed') { confirmAlsaOff(); return; }
            if (!(s.state === 'on' || s.state === 'lg')) { message(T('USB sound is off'), p(esc(T('Turn USB sound on first.')))); return; }
            if (!d.present) { message(T('No USB device'), p(esc(T('Plug in a USB headset, speaker or DAC.  The TV usually switches to it by itself.')))); return; }
            if (s.usbOutput) { message(T('Already on the USB device'), p(esc(T('The sound already goes to {name}.', { name: d.name })))); return; }
            act(T('Switching to {name}', { name: d.name }), 'use');
        },
        alsaStartup: function () {
            confirm(T('Resume ALSA compatibility at startup?'),
                p(esc(T('On future starts, the app may restart LG\'s audio services once for this USB device.  Sound may stop briefly.  Turning compatibility off clears this permission.'))),
                function () { act(T('Saving'), 'alsa-startup --accept-audio-restarts'); });
        },
        where: function () {
            message(T('Where to find it'),
                p(esc(T('With USB sound on, LG\'s own menu has the USB device:'))) + menuPath() +
                p(esc(T('LG\'s help text there: "Enjoy TV sound through USB headset and USB speaker.  It may not work properly depending on the connected device because of compatibility issues."'))) +
                p(esc(T('Plugging a device in switches to it by itself.  Unplugging goes back to what you had before: LG sometimes picks plain TV Speaker there, so USB Audio puts back the output you had, soundbar included.'))));
        },
        works: function () {
            message(T('What works'),
                p(esc(T('USB headsets, USB speakers and USB DACs that work without a driver on a computer (USB Audio Class).'))) +
                p(esc(T('Sound from every app and input.  The TV decodes Dolby Digital, AAC and the rest, then sends plain PCM over USB, so a stereo device gets the TV\'s mix in stereo.'))) +
                p(esc(T('Lip sync is LG\'s own, as on its other outputs.  A headset\'s volume and mute buttons change the TV\'s volume.'))) +
                p(esc(T('Not on this output: Sound Mode and the equalizer (LG shows "Not Supported"), and Dolby passthrough.'))));
        },
        output: outputChooser,
        vol: function () {
            var cp = (state && state.copy) || {};
            message(T('USB volume'), p(esc(T('Press ◀ or ▶ on this row to change it.  It\'s kept for each USB device, up to {cap}%.', { cap: cp.volumeCap || 100 }))));
        },
        delay: function () {
            message(T('Audio delay'), p(esc(T('Press ◀ or ▶ on this row to change it, 20 ms at a time.  Lower is closer to the picture; if the sound crackles, raise it.'))));
        },
        usbonly: function () {
            var cp = (state && state.copy) || {};
            act(T('Saving'), 'set usbonly ' + (cp.usbOnly ? 'off' : 'on'), function (ok, text) { if (ok) { closeOverlay(); } else { message(T('Something went wrong'), pre(text)); } });
        },
        follow: function () {
            var cp = (state && state.copy) || {};
            act(T('Saving'), 'set follow ' + (cp.follow ? 'off' : 'on'), function (ok, text) { if (ok) { closeOverlay(); } else { message(T('Something went wrong'), pre(text)); } });
        },
        chan: function () {
            var cp = (state && state.copy) || {};
            var next = cp.channels === 'stereo' || !cp.channels ? 'swap' : (cp.channels === 'swap' ? 'mono' : 'stereo');
            act(T('Saving'), 'set channels ' + next, function (ok, text) { if (ok) { closeOverlay(); } else { message(T('Something went wrong'), pre(text)); } });
        },
        eq: function () { eqOpen(); },
        boost: function () {},
        balance: function () {},
        step: function () {},
        cap: function () {},
        night: function () {
            var cp = (state && state.copy) || {};
            act(T('Saving'), 'set night ' + (cp.night ? 'off' : 'on'), function (ok, text) { if (ok) { closeOverlay(); } else { message(T('Something went wrong'), pre(text)); } });
        },
        quality: function () {
            var q = ((state && state.copy) || {}).quality;
            if (!q) { return; }
            message(T('Sound quality'), '<table>' +
                row(T('From the TV'), esc(fmtName(q.in))) + row(T('To the USB device'), esc(fmtName(q.out))) +
                row(T('Clock matching'), esc(T('{p} ppm, by resampling, never dropped samples', { p: q.ppm }))) +
                row(T('Loudest, in'), esc(q.peakIn + ' dBFS')) + row(T('Loudest, out'), esc(q.peakOut + ' dBFS')) +
                row(T('Limiter'), esc(q.limiter < -0.05 ? T('{d} dB at most', { d: q.limiter }) : T('not needed'))) +
                row(T('Dropouts'), esc(String(q.xruns || 0)), q.xruns ? 'warn' : 'ok') + '</table>');
        },
        findfeed: function () {
            confirm(T('Find the TV\'s sound?'),
                p(esc(T('Play something on the TV with the sound up first.  USB Audio listens to each of the TV\'s sound feeds for 2 seconds and keeps the one with sound.'))),
                function () { act(T('Finding the TV\'s sound'), 'find-feed'); });
        },
        test: function () { tone(''); },
        left: function () { tone('left'); },
        right: function () { tone('right'); },
        device: function () {
            var d = (state && state.device) || {};
            if (!d.present) { message(T('Device details'), p(esc(T('No USB sound device is plugged in.')))); return; }
            message(T('Device details'), '<table>' +
                row(T('Name'), esc(d.name)) + row(T('Card'), esc(d.card)) +
                row(T('Channels'), esc(d.channels + ' (' + chName(d.channels) + ')')) +
                row(T('Sample rates'), esc(String(d.rates).replace(/,\s*/g, ', ') + ' Hz')) +
                (d.formats ? row(T('Formats'), esc(d.formats), d.sixteenBit === false ? 'warn' : '') : '') +
                row(T('Sound to it'), d.playing ? esc(T('Yes')) : esc(T('No')), d.playing ? 'ok' : 'dim') + '</table>');
        },
        update: function () { showUpdate(); },
        help: function () {
            busy = true;
            working(T('Making a report'));
            runScript('report', function (ok, out) {
                busy = false;
                var start = (out || '').split('\n').filter(function (l) { return l.trim(); }).slice(0, 7).join('\n');
                var s = state || {}, d = s.device || {};
                var model = ((start.match(/^Model: *(.*)$/m) || [])[1] || '').trim();
                var tv = tvLine(s, model), rel = parseInt(s.webos, 10);
                var short = [model, s.webos ? 'webOS ' + (rel >= 7 ? rel + 15 : s.webos) : ''].filter(function (x) { return x; }).join(', ');
                var fields = { tv: tv, device: d.present ? d.name : '', report: start };
                var works = ok ? qrSvg(issueLink('tv-report.yml', '[TV] ' + short, fields)) : '';
                var bug = ok ? qrSvg(issueLink('bug-report.yml', '[Bug] ' + short + ': ', fields)) : '';
                var phone = works && bug ?
                    p(esc(T('Scan with your phone: GitHub opens the form with this TV\'s details filled in.  Nothing is sent until you post it.'))) +
                    '<div class="qrs">' +
                    '<div class="qr"><div class="qrimg">' + works + '</div><span><b>' + esc(T('TV report')) + '</b>' + esc(T('Tried it?  Worked or not, it tells everyone which TVs and devices work.')) + '</span></div>' +
                    '<div class="qr"><div class="qrimg">' + bug + '</div><span><b>' + esc(T('Bug report')) + '</b>' + esc(T('Something doesn\'t work the way it should.')) + '</span></div>' +
                    '</div>' +
                    p('<span class="dim">' + esc(T('Questions: {url}', { url: HELP_URL.replace(/^https:\/\//, '') })) + '</span>') :
                    '<div class="qr"><img src="help-qr.svg" alt=""><span>' + esc(T('Scan for help on your phone: ask in GitHub Discussions, and paste the report there.')) +
                    '<small>' + esc(HELP_URL.replace(/^https:\/\//, '')) + '</small></span></div>';
                message(T('Help and report'),
                    p(esc(T('The start of the report is below.  Over SSH, the whole report: sh /var/lib/webosbrew/usb-audio/usb-audio.sh report'))) +
                    pre(start) + phone +
                    (works && bug ? '' : p('<span class="dim">' + esc(T('The report stays in English, so anyone can read it on GitHub.')) + '</span>')));
            });
        },
        // Auto (the TV's menu language), then each language in turn
        lang: function () {
            if (I18N && I18N.next()) {
                try { window.sessionStorage.setItem('ua.focus', 'lang'); } catch (e) { /* not kept */ }
                window.location.reload();
            }
        },
        licenses: function () {
            message(T('Licenses'),
                p('<b>USB Audio</b>') +
                p(esc(T('MIT License.  Copyright (c) 2026 OhMyBahGosh.  The full license is in the app\'s LICENSE file and on GitHub.'))) +
                p('<b>TweetNaCl-js 1.0.3</b>') +
                p(esc(T('Public domain (the Unlicense).  It checks an update\'s signature before the app installs it.'))) +
                p('<b>QR Code Generator for JavaScript 1.4.4</b>') +
                p(esc(T('MIT License.  Copyright (c) 2009 Kazuhiko Arase.  It draws the QR codes in Help and report.'))) +
                p('<b>tinyalsa</b>') +
                p(esc(T('BSD 3-Clause License.  Copyright (c) 2011 The Android Open Source Project, (c) 2019 The Linux Foundation.  The copier for Speakers + USB uses it to talk to the sound devices.'))) +
                p('<span class="dim">' + esc(T('Not affiliated with LG Electronics.  LG and webOS are trademarks of their owners.')) + '</span>'));
        },
        about: function () {
            message(T('About USB Audio'),
                p(esc(T('USB Audio {v} turns on LG\'s hidden USB sound output on rooted LG TVs.', { v: (state && state.version) || '' }))) +
                p(esc(T('MIT License, by OhMyBahGosh.  {repo}', { repo: REPO }))) +
                p(esc(T('Thanks to Glasshouse for documenting where LG keeps the switch.'))) +
                p(esc(T('Thanks to exkc, whose hackprofiles found LG\'s USB audio lock first, by a different route.'))) +
                p('<span class="dim">' + esc(T('Not affiliated with LG Electronics.  LG and webOS are trademarks of their owners.')) + '</span>'));
        }
    };

    // A row's line under its title, with an optional colored tag before it
    function hint(id, text, tag, cls) {
        $(id + '-hint').innerHTML = (tag ? '<span class="tag ' + (cls || 'gray') + '">' + esc(tag) + '</span>' : '') + esc(text);
    }

    // ------------------------------------------------------------------ updates
    // The same as FW Block's and LG-USB-2-ETH0's: a newer signed release gets
    // its own row at the top of the More tab, the tab gets a dot, and the
    // first time it's found the app opens on it, unless the remote has been
    // used since.  Its notes show before installing, and What's new after.

    var upd = null;
    // A network that isn't up yet (the TV just turned on) or a slow first
    // answer: tried again quietly, a few times, before any error is shown
    var RETRY_AFTER = [4000, 10000, 25000];
    function networkish(e) { return !e || e === 'no-answer' || /^(http-5|E[A-Z]|network|socket)/.test(e); }
    function checkUpdate(cb, attempt) {
        attempt = attempt || 0;
        var lang = (I18N && I18N.lang) || 'en';
        runScript('update-check' + (lang === 'en' ? '' : ' ' + lang), function (ok, out) {
            var r = parse(out) || { error: 'no-answer' };
            if (r.error && networkish(r.error) && attempt < RETRY_AFTER.length) {
                setTimeout(function () { checkUpdate(cb, attempt + 1); }, RETRY_AFTER[attempt]);
                return;
            }
            upd = r;
            updateHint();
            if (cb) { cb(); }
        });
    }
    var navigated = false, updateShown = false;
    function updateRow() {
        var on = !!(upd && upd.newer && !upd.error);
        $('upd-row').style.display = on ? '' : 'none';
        $('updates-row').style.display = on ? 'none' : '';
        if (on) {
            $('upd-title').textContent = T('Update to v{v}', { v: upd.latest });
            $('upd-sub').textContent = T('you have v{v}.  A signed release.', { v: (state && state.version) || upd.current || '' });
            if (!navigated && !updateShown && !overlayMode && !busy) { tab = 'more'; current = 0; onTabs = false; }
            updateShown = true;
        }
        fitRows();
        if (!overlayMode) { focusCurrent(); }
    }
    function updateHint() {
        updateRow();
        var v = (state && state.version) || (upd && upd.current) || '';
        if (!upd) { hint('update', T('v{v}, checking for a newer one…', { v: v })); return; }
        if (upd.error) { hint('update', T('v{v}.  Couldn\'t check for a newer one: {e}', { v: v, e: updErr(upd.error) })); return; }
        if (upd.newer) { hint('update', T('v{v} is out, with what\'s new', { v: upd.latest }), T('Update'), 'amber'); return; }
        hint('update', T('v{v}, the latest', { v: v }), T('Up to date'), 'green');
    }
    // An update error code in plain words
    function updErr(e) {
        return {
            'no-node': T('this TV has no Node.js to check with'),
            'bad-signature': T('the release isn\'t signed with the project\'s key, so it wasn\'t trusted'),
            'unexpected-url': T('the release points somewhere it shouldn\'t, so it wasn\'t trusted'),
            'bad-manifest': T('the release\'s details couldn\'t be read'),
            'nothing-newer': T('there\'s nothing newer'),
            'bad-check': T('the last check didn\'t look right, so check again'),
            'alsa-off-required': T('restore stock audio first'),
            'no-answer': T('no answer from GitHub')
        }[e] || (/^(http-|E[A-Z]|network|too-big|insecure)/.test(e || '') ? T('no answer from GitHub') + ' (' + e + ')' : (e || '?'));
    }
    // Changelog markdown, lightly: ### headings (translated), - items with a
    // **bold** summary, `code`, [links](...) as plain text, > notes
    function mdHtml(md) {
        var heads = { Added: T('Added'), Changed: T('Changed'), Fixed: T('Fixed'), Removed: T('Removed'), Security: T('Security') };
        function inline(t) {
            return esc(t).replace(/\[([^\]]+)\]\([^)]*\)/g, '$1').replace(/\*\*([^*]+)\*\*/g, '<b>$1</b>').replace(/`([^`]+)`/g, '<code>$1</code>');
        }
        var html = '', list = false;
        String(md || '').replace(/\r/g, '').split('\n').forEach(function (line) {
            var h = /^###\s+(.+)/.exec(line), it = /^- (.+)/.exec(line), sub = /^\s+- (.+)/.exec(line);
            if (!h && !it && !sub && list && !/^\s+\S/.test(line)) { html += '</ul>'; list = false; }
            if (h) { html += '<h4>' + esc(heads[h[1].trim()] || h[1].trim()) + '</h4>'; }
            else if (it) { if (!list) { html += '<ul>'; list = true; } html += '<li>' + inline(it[1]) + '</li>'; }
            else if (sub) { html += '<li class="sub">' + inline(sub[1]) + '</li>'; }
            else if (/^>\s?/.test(line)) { html += '<p class="note">' + inline(line.replace(/^>\s?/, '')) + '</p>'; }
            else if (/\S/.test(line)) { html += '<p>' + inline(line) + '</p>'; }
        });
        if (list) { html += '</ul>'; }
        return html;
    }
    // TRANSLATED: the notes are in the app's language; otherwise they're labeled English
    function notesHtml(text, translated) {
        return (translated ? '' : '<p class="dim">' + esc(T('What\'s new, from the release notes (in English):')) + '</p>') + '<div class="notes">' + mdHtml(text) + '</div>';
    }
    function showUpdate() {
        if (!upd || upd.error) {
            message(T('Updates'), p(esc(T('Couldn\'t check GitHub for a newer USB Audio: {e}.  Check the TV is online and try again.', { e: updErr(upd && upd.error) }))));
            return;
        }
        if (!upd.newer) {
            message(T('Updates'), p(esc(T('USB Audio v{v} is the latest.', { v: upd.current }))) + p(esc(T('Releases are signed, and the app checks the signature before it installs one.'))));
            return;
        }
        if (state && alsaPending(state)) { confirmAlsaOff(showUpdate); return; }
        confirm(T('Update to v{v}?', { v: upd.latest }),
            (upd.notesLang ? notesHtml(upd.notesLang, true) : (upd.notes ? notesHtml(upd.notes) : '')) +
            p(esc(T('The Homebrew Channel downloads and installs it, after checking it\'s the signed release.  The app closes and opens again.  USB sound stays as it is the whole time.'))),
            function () {
                busy = true;
                working(T('Updating to v{v}', { v: upd.latest }));
                runScript('update-install', function (ok, out) {
                    var r = parse(out) || {};
                    if (r.error) { busy = false; message(T('Updates'), p(esc(T('The update didn\'t start: {e}', { e: updErr(r.error) })))); return; }
                    var tries = 0;
                    var poll = setInterval(function () {
                        runScript('update-status', function (ok2, out2) {
                            var st = parse(out2) || {};
                            tries++;
                            if (st.state === 'failed' || tries > 200) {
                                clearInterval(poll);
                                busy = false;
                                message(T('Updates'), p(esc(T('The update failed: {e}.  Nothing changed: USB Audio v{v} is still installed.', { e: updErr(st.error), v: upd.current }))));
                            }
                        });
                    }, 3000);
                });
            });
    }
    // Opened again after an update: what's new
    function launchParams() {
        if (window.UA_DEMO_LAUNCH) { return window.UA_DEMO_LAUNCH; }
        try { return JSON.parse((window.PalmSystem && window.PalmSystem.launchParams) || '{}') || {}; } catch (e) { return {}; }
    }
    // What's new in this version, in the app's language when it's translated
    // (whatsnew.js, made at build time from the changelogs)
    function showUpdated(v) {
        var wn = window.UA_WHATSNEW, lang = (I18N && I18N.lang) || 'en';
        if (wn && wn.version === v) {
            var t = (lang !== 'en' && wn.i18n && wn.i18n[lang]) || '';
            message(T('Updated to v{v}', { v: v }), notesHtml(t || wn.md, lang === 'en' || !!t));
            return;
        }
        runScript('changes ' + shq(v), function (ok, out) {
            message(T('Updated to v{v}', { v: v }), out ? notesHtml(out, lang === 'en') : '');
        });
    }

    // ------------------------------------------------------------------ tabs

    function tabRows(t) {
        return Array.prototype.slice.call(document.querySelectorAll('.btn[data-tab="' + t + '"]')).filter(function (b) {
            return b.style.display !== 'none';
        });
    }
    function fitRows() {
        Array.prototype.slice.call(document.querySelectorAll('.tab')).forEach(function (el) {
            var t = el.getAttribute('data-tab');
            // A dot on a tab, not open, with an app update waiting in it
            var news = t !== tab && tabRows(t).some(function (b) { return / btn-update/.test(b.className); });
            el.className = 'tab' + (t === tab ? ' on' : '') + (news ? ' news' : '');
        });
        Array.prototype.slice.call(document.querySelectorAll('.btn')).forEach(function (b) {
            b.className = b.className.replace(/ ?off-tab/g, '') + (b.getAttribute('data-tab') === tab ? '' : ' off-tab');
        });
        var bar = $('tabs');
        bar.className = 'tabs';
        if (bar.scrollWidth > bar.clientWidth) { bar.className = 'tabs small'; }
    }
    function openTab(t) { tab = t; current = 0; fitRows(); focusCurrent(); }
    function stepTab(dir) {
        var i = TABS.indexOf(tab) + dir;
        // Tune shows only for speakers + USB
        while (i >= 0 && i < TABS.length && document.querySelector('.tab[data-tab="' + TABS[i] + '"]').style.display === 'none') { i += dir; }
        if (i >= 0 && i < TABS.length) { openTab(TABS[i]); }
    }

    // ------------------------------------------------------------------ remote

    function buttons() { return tabRows(tab); }
    function focusCurrent() {
        if (overlayMode) { return; }
        var tabEl = onTabs ? document.querySelector('.tab[data-tab="' + tab + '"]') : null;
        var list = buttons();
        if (!list.length) { $('rail').className = 'rail'; if (tabEl) { tabEl.focus(); } return; }
        if (current >= list.length) { current = list.length - 1; }
        // Scroll so the focused row shows whole, starting at a row's top edge
        var box = $('rows'), first = 0, used = 0;
        for (var i = current; i >= 0; i--) {
            used += list[i].offsetHeight + 14;
            if (used - 14 > box.clientHeight) { break; }
            first = i;
        }
        box.scrollTop = first > 0 ? list[first].offsetTop - list[0].offsetTop : 0;
        // A row that doesn't fit whole is hidden, not cut off, and the rail
        // shows there's more above or below
        var top = box.scrollTop, bottom = top + box.clientHeight, above = false, below = false;
        var shown = 0, firstShown = -1;
        for (var j = 0; j < list.length; j++) {
            var rt = list[j].offsetTop - list[0].offsetTop, rb = rt + list[j].offsetHeight;
            var whole = rt >= top - 1 && rb <= bottom + 1;
            list[j].style.visibility = whole ? '' : 'hidden';
            if (whole) { shown++; if (firstShown < 0) { firstShown = j; } }
            if (!whole && rb <= top + 1) { above = true; }
            if (!whole && rt >= top) { below = true; }
        }
        var rail = $('rail'), more = above || below;
        rail.className = 'rail' + (more ? ' show' : '');
        if (more) {
            var last = list[firstShown + shown - 1];
            var h = last.offsetTop - list[0].offsetTop + last.offsetHeight - top;
            rail.style.top = (box.offsetTop + 22) + 'px';
            rail.style.height = Math.max(h - 44, 60) + 'px';
            var track = rail.clientHeight;
            $('rail-thumb').style.height = Math.max(track * shown / list.length, 24) + 'px';
            $('rail-thumb').style.top = (track * firstShown / list.length) + 'px';
            rail.children[0].className = 'rail-cap up' + (above ? ' lit' : '');
            rail.children[2].className = 'rail-cap down' + (below ? ' lit' : '');
        }
        if (tabEl) { tabEl.focus(); } else { list[current].focus({ preventScroll: true }); }
    }
    function exitApp() {
        if (window.PalmSystem && window.PalmSystem.platformBack) { window.PalmSystem.platformBack(); }
        else { window.close(); }
    }
    function isBack(k) { return k === KEY.BACK || k === KEY.ESC || k === KEY.BACKSPACE; }
    function press(btn) {
        if (btn && !busy && !overlayMode) { actions[btn.getAttribute('data-action')](); }
    }

    document.addEventListener('keydown', function (e) {
        var k = e.keyCode;
        navigated = true;
        if (overlayMode) {
            e.preventDefault();
            if (overlayMode === 'busy') { return; }
            if (overlayMode === 'eq' && eqEdit) { eqKey(k); return; }
            if (overlayMode === 'output') {
                if (k === KEY.UP || k === KEY.DOWN) {
                    outputIndex = Math.max(0, Math.min(OUTPUTS.length - 1, outputIndex + (k === KEY.DOWN ? 1 : -1)));
                    focusOutput();
                } else if (k === KEY.ENTER) { chooseOutput(outputIndex); }
                else if (isBack(k)) { closeOverlay(); }
                return;
            }
            if (k === KEY.UP || k === KEY.DOWN) {
                var sc = scroller();
                if (sc) { sc.scrollTop += (k === KEY.DOWN ? 1 : -1) * Math.round(sc.clientHeight * 0.6); scrollMarks(sc); }
                return;
            }
            if (k === KEY.ENTER && overlayMode === 'confirm' && onConfirm) { var fn = onConfirm; onConfirm = null; fn(); }
            else if (k === KEY.ENTER || isBack(k)) { closeOverlay(); }
            return;
        }
        var list = buttons();
        if (onTabs) {
            if (k === KEY.LEFT) { stepTab(-1); }
            else if (k === KEY.RIGHT) { stepTab(1); }
            else if (k === KEY.DOWN || k === KEY.ENTER) { onTabs = false; current = 0; focusCurrent(); }
            else if (isBack(k)) { exitApp(); }
            e.preventDefault();
            return;
        }
        var adj = list[current] && list[current].getAttribute('data-adjust');
        if (adj && (k === KEY.LEFT || k === KEY.RIGHT) && !/disabled/.test(list[current].className)) {
            adjusters[adj](k === KEY.LEFT ? -1 : 1);
            e.preventDefault();
            return;
        }
        if (k === KEY.DOWN) { current = Math.min(current + 1, list.length - 1); focusCurrent(); }
        else if (k === KEY.UP && current === 0) { onTabs = true; focusCurrent(); }
        else if (k === KEY.UP) { current = Math.max(current - 1, 0); focusCurrent(); }
        else if (k === KEY.LEFT) { stepTab(-1); }
        else if (k === KEY.RIGHT) { stepTab(1); }
        else if (k === KEY.ENTER) { press(list[current]); }
        else if (isBack(k)) { exitApp(); }
        else { return; }
        e.preventDefault();
    });

    // Magic Remote pointer: hovering moves the focus, clicking acts
    Array.prototype.slice.call(document.querySelectorAll('.btn')).forEach(function (btn) {
        btn.addEventListener('mouseover', function () { if (!overlayMode) { navigated = true; onTabs = false; current = buttons().indexOf(btn); focusCurrent(); } });
        btn.addEventListener('click', function () { current = buttons().indexOf(btn); press(btn); });
    });
    Array.prototype.slice.call(document.querySelectorAll('.tab')).forEach(function (el) {
        el.addEventListener('click', function () { if (!overlayMode) { navigated = true; onTabs = true; openTab(el.getAttribute('data-tab')); } });
    });
    $('overlay').addEventListener('click', function () {
        if (overlayMode === 'confirm' && onConfirm) { var fn = onConfirm; onConfirm = null; fn(); }
        else if (overlayMode === 'message') { closeOverlay(); }
    });

    document.addEventListener('webOSRelaunch', function () { if (!busy) { refresh(); } });
    document.addEventListener('visibilitychange', function () { if (!document.hidden && !busy) { refresh(); } });
    // Check again now and then: a device plugged in or out shows up
    setInterval(function () { if (!document.hidden && !busy && !overlayMode) { refresh(); } }, 5000);

    function fitScreen() {
        var w = window.innerWidth || 1920, h = window.innerHeight || 1080;
        var z = Math.min(w / 1920, h / 1080);
        document.body.style.zoom = (z > 0.3 && z < 0.98) ? String(z) : '';
    }
    fitScreen();
    window.addEventListener('resize', fitScreen);
    if (I18N) { I18N.translatePage(document.body); }
    $('lang-hint').textContent = I18N ? I18N.label() : 'English';
    $('where-hint').textContent = T('Settings > Sound > Sound Out > Use Wired Speaker');
    fitRows();
    // Back on the Language row after picking one (the page reloads)
    try {
        if (window.sessionStorage.getItem('ua.focus') === 'lang') {
            window.sessionStorage.removeItem('ua.focus');
            tab = 'more';
            fitRows();
            current = buttons().indexOf(document.querySelector('[data-action="lang"]'));
        }
    } catch (e) { /* first row */ }
    focusCurrent();
    refresh(function () {
        updateHint();
        var lp = launchParams();
        if (lp.updated && /^[0-9.]+$/.test(lp.updated)) { showUpdated(lp.updated); }
        // A newer USB Audio?  Asked once each time the app opens
        if (!window.UA_DEMO_NO_UPDATE) { checkUpdate(); }
    });
}());
