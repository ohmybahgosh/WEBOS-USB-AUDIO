// The TV app's demo: fake TVs for screenshots.  Pick one with ?tv=NAME.
(function () {
var now = Math.round(Date.now() / 1000);
function tv(o) {
    var base = { version: '1.0.0', state: 'on', supported: true, fails: [], flagLive: true, flagStock: false,
        owners: ['org.ohmybahgosh.usbaudio'], added: true, hook: true, override: 'none', kernel: 'ready',
        soundOutput: 'tv_speaker_external_arc', usbOutput: false, prevOutput: 'tv_speaker_external_arc',
        device: { present: false, card: '', name: '', channels: '', rates: '', playing: false },
        lastApply: { time: now - 7400, result: 'on (saved copy: cleaned)' }, webos: '10.3.1', firmware: '33.31.68' };
    for (var k in o) { base[k] = o[k]; }
    return base;
}
var headset = { present: true, card: '2', name: 'USB Audio Device', channels: '2', rates: '48000', playing: true };
var TVS = {
    off: tv({ state: 'off', flagLive: false, owners: [], added: false, hook: false, lastApply: { time: 0, result: '' } }),
    on: tv({}),
    playing: tv({ soundOutput: 'usb_speaker', usbOutput: true, device: headset }),
    plugged: tv({ device: { present: true, card: '2', name: 'Schiit Modi+', channels: '2', rates: '44100, 48000, 96000, 192000', playing: false } }),
    shared: tv({ owners: ['org.ohmybahgosh.usbaudio', 'app.tivibro.tv'], soundOutput: 'usb_speaker', usbOutput: true, device: headset }),
    flex: tv({ state: 'lg', flagStock: true, owners: [], added: false, hook: false, lastApply: { time: 0, result: '' } }),
    // A G4 on webOS 26: LG's own USB audio module, not loaded until "on"
    module: tv({ state: 'off', flagLive: false, owners: [], added: false, hook: false, kernel: 'module', lastApply: { time: 0, result: '' }, webos: '11.0.1', firmware: '03.10.05' }),
    unavailable: tv({ state: 'unavailable', supported: false, fails: ['audiod'], flagLive: false, owners: [], hook: false, lastApply: { time: 0, result: '' }, webos: '6.4.0' })
};
var REPORT = 'USB Audio 1.0.0 report, 2026-11-28 17:02:11\nModel: OLED65C2PUA\nwebOS: 10.3.1  firmware: 33.31.68  chip: o22  kernel: 5.4.268-329.ptl4tv.5\nnode: v16.20.2\n\nUSB sound: On\nTurned on by: org.ohmybahgosh.usbaudio\nUSB device: USB Audio Device (card 2, 2 channels, 48000 Hz, playing)\nSound Out: usb_speaker\nLast start: Sat Nov 28 15:01:02 2026: on (saved copy: cleaned)\n';
var m = /[?&]tv=(\w+)/.exec(window.location.search);
var s = TVS[(m && m[1]) || 'playing'] || TVS.playing;
// ?updated=VERSION: opened again by the Homebrew Channel after an update
var up = /[?&]updated=([0-9.]+)/.exec(window.location.search);
if (up) { window.UA_DEMO_LAUNCH = { updated: up[1] }; }
window.UA_DEMO = function (args, cb) {
    var a = args.split(' ')[0];
    setTimeout(function () {
        if (a === 'status') { cb(true, JSON.stringify(s), ''); }
        else if (a === 'report') { cb(true, REPORT, ''); }
        else if (a === 'test') { cb(true, 'Played a 3 second tone (both) through usb_speaker.\n', ''); }
        else if (a === 'on') { s.state = 'on'; s.hook = true; s.owners = ['org.ohmybahgosh.usbaudio']; cb(true, 'USB sound is on.  Plug in a USB headset, speaker or DAC, or pick it in Settings > Sound > Sound Out > Use Wired Speaker > USB Device.\n', ''); }
        else if (a === 'off') { s.state = 'off'; s.hook = false; s.owners = []; s.usbOutput = false; s.soundOutput = s.prevOutput; cb(true, 'USB sound is off, and the TV is as LG ships it.\n', ''); }
        else if (a === 'use') { s.usbOutput = true; s.soundOutput = 'usb_speaker'; cb(true, 'The sound now goes to ' + s.device.name + '.\n', ''); }
        else if (a === 'update-check') {
            // ?upd=1: a newer signed release waiting
            if (/[?&]upd=1/.test(window.location.search)) {
                setTimeout(function () { cb(true, JSON.stringify({ current: '1.0.0', latest: '1.1.0', newer: true, ipkUrl: 'x', sha256: 'x', published: '2026-12-05T12:00:00Z',
                    notes: '### Added\n\n- **Multichannel USB sound cards.**  A 5.1 or 7.1 USB card gets the TV\'s surround mix, not a stereo fold-down.\n\n### Fixed\n\n- **Quick Settings no longer shows Loading on the Sound Out tile** after plugging a headset in.' }), ''); }, 150);
            } else { cb(true, '{"current":"1.0.0","latest":"1.0.0","newer":false,"ipkUrl":"","sha256":"","notes":"","published":""}', ''); }
        }
        else if (a === 'update-install') { cb(true, '{"state":"starting","version":"1.1.0","error":""}', ''); }
        else if (a === 'update-status') { cb(true, '{"state":"installing","version":"1.1.0","error":""}', ''); }
        else { cb(false, '', 'unknown'); }
    }, 60);
};
}());
