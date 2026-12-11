// tests/page-test.js - see page-test.sh. Usage: node page-test.js <plugin folder>
'use strict';
const fs = require('fs');
const { JSDOM } = require('jsdom');
const P = process.argv[2];
let fail = 0;
function ok(cond, text) { console.log((cond ? 'ok   ' : 'FAIL ') + text); if (!cond) fail = 1; }
const tick = (ms) => new Promise((r) => setTimeout(r, ms || 0));

// the last inline script of a .page file, with the PHP tags taken out (<?=...?> becomes true: "NUT is running", dark theme)
function pageScript(file) {
    const blocks = fs.readFileSync(file, 'utf8').match(/<script type="text\/javascript">[\s\S]*?<\/script>/g);
    return blocks[blocks.length - 1].replace(/^<script[^>]*>/, '').replace(/<\/script>$/, '')
        .replace(/<\?=[\s\S]*?\?>/g, 'true').replace(/<\?[\s\S]*?\?>/g, '');
}

// a page with jQuery whose $.post / $.getJSON only record the request; the test answers it later
async function page(html, script) {
    const dom = new JSDOM('<!DOCTYPE html><body>' + html + '</body>', { runScripts: 'outside-only', pretendToBeVisual: true });
    const w = dom.window, $ = require('jquery')(w);
    w.$ = w.jQuery = $;
    const reqs = [], swals = [];
    function held(url, data, cb) {
        const d = $.Deferred(), r = { url, data, open: true,
            answer(v) { r.open = false; if (cb) cb(v); d.resolve(v); }, failed() { r.open = false; d.reject(); } };
        reqs.push(r);
        return d.promise();
    }
    $.post = held; $.getJSON = held;
    w.swal = function () { swals.push(arguments[0] && arguments[0].title ? arguments[0].title + ': ' + arguments[0].text : Array.from(arguments).join(': ')); };
    w.CodeMirror = { fromTextArea(ta) { return { v: '', setValue(v) { this.v = v; }, getValue() { return this.v; }, save() { ta.value = this.v; }, setSize() {} }; } };
    $.fn.fileTreeAttach = function () { return this; };
    w.eval(script);
    await new Promise((r) => $(r));
    await tick();
    return { w, $, reqs, swals, last: (re) => reqs.filter((r) => re.test(r.url)).pop() };
}
const field = (data, name) => Array.isArray(data) ? (data.find((f) => f.name === name) || {}).value : data[name];

async function commands() {
    const html = '<form id="nutcmds"><input name="nutcmduser" value="admin"><input name="nutcmdpass" value="pw"><input type="checkbox" id="nutcmdwait">' +
        '<input type="hidden" id="nutcmdname" name="nutcmdname" value=""><input type="text" name="nutcmdarg" id="nutcmdarg" value="">' +
        '<input type="button" id="nutcmd-1" data-cmd="test.battery.start" class="nutcmdbutton" value="Execute Command" disabled>' +
        '<input type="checkbox" id="nutcmd-1-cb" data-relbutt="nutcmd-1" class="nutcmdconfirmbox">' +
        '<select id="nutoutups"><option>ups</option><option>ups2</option></select><span id="nutoutmsg"></span><span id="nutoutwarn"></span>' +
        '<table id="nutouttbl"><tbody id="nutoutbody"></tbody></table>' +
        '<select id="nutrwups"><option>ups</option><option>ups2</option></select><table id="nutrwtbl"><tbody id="nutrwbody"></tbody></table></form>';
    const outlets = (who) => ({ success: { outlets: { 1: { desc: who + ' outlet', status: 'on', switchable: 'yes', cmds: { on: who + '.outlet.1.load.on', off: who + '.outlet.1.load.off' } } } } });
    const vars = (who) => ({ success: { vars: { 'ups.delay.shutdown': { desc: who + ' delay', type: 'STRING', value: '20', options: [], maxlen: 10 } } } });
    const p = await page(html, pageScript(P + '/NUTcommands.page'));
    const { $, reqs } = p;
    const outReq = () => reqs.filter((r) => r.data.nutaction === 'outlets');
    const rwReq = () => reqs.filter((r) => r.data.action === 'list');
    const shown = (sel) => $(sel + ' tr td:nth-child(2)').map((i, e) => $(e).text()).get().join(',');

    // control: one request, one answer
    ok(outReq().length === 1 && outReq()[0].data.nutups === 'ups', 'commands control: the page asks for the outlets of the first UPS');
    outReq()[0].answer(outlets('ups'));
    ok(shown('#nutoutbody') === 'ups outlet', 'commands control: its answer is listed (' + shown('#nutoutbody') + ')');
    $('#nutoutbody .nutoutbtn[data-act=on]').trigger('click');
    let run = reqs[reqs.length - 1];
    ok(run.data.nutcmdname === 'ups.outlet.1.load.on' && run.data.nutups === 'ups', 'commands control: "On" sends that outlet\'s command to that UPS');
    run.answer({ success: { response: 'OK' } });      // the page lists the outlets again
    outReq().pop().answer(outlets('ups'));

    // the user picks ups2, then ups again; the answer for ups2 arrives last
    $('#nutoutups').val('ups2').trigger('change'); const a2 = outReq().pop();
    $('#nutoutups').val('ups').trigger('change'); const a1 = outReq().pop();
    a1.answer(outlets('ups')); a2.answer(outlets('ups2'));
    ok(shown('#nutoutbody') === 'ups outlet', 'commands: a late answer for another UPS is not added to the outlet list (' + shown('#nutoutbody') + ', selected: ' + $('#nutoutups').val() + ')');
    // the answer for the UPS picked before arrives while the one for the current pick is still on its way
    $('#nutoutups').val('ups2').trigger('change'); const b2 = outReq().pop();
    $('#nutoutups').val('ups').trigger('change'); const b1 = outReq().pop();
    b2.answer(outlets('ups2'));
    const early = $('#nutoutbody .nutoutbtn[data-act=on]');
    let wrong = '';
    if (early.length) { early.trigger('click'); run = reqs[reqs.length - 1]; wrong = run.data.nutcmdname + ' -> ' + run.data.nutups; }
    ok(!early.length, 'commands: while the answer for the selected UPS is on its way, no outlet of another UPS can be switched' + (wrong ? ' (sent ' + wrong + ')' : ''));
    b1.answer(outlets('ups'));
    // the selector shows another UPS than the rows (changed without the page noticing): the rows decide
    $('#nutoutups').val('ups2');
    $('#nutoutbody .nutoutbtn[data-act=on]').trigger('click'); run = reqs[reqs.length - 1];
    ok(run.data.nutcmdname === 'ups.outlet.1.load.on' && run.data.nutups === 'ups', 'commands: an outlet button acts on the UPS its row came from (' + run.data.nutcmdname + ' -> ' + run.data.nutups + ')');

    // the same for the writable variables
    rwReq()[0].answer(vars('ups'));
    ok($('#nutrwbody span').text() === 'ups delay', 'variables control: the variables of the first UPS are listed');
    $('#nutrwups').val('ups2').trigger('change'); const v2 = rwReq().pop();
    $('#nutrwups').val('ups').trigger('change'); const v1 = rwReq().pop();
    v1.answer(vars('ups')); v2.answer(vars('ups2'));
    ok($('#nutrwbody span').text() === 'ups delay', 'variables: a late answer for another UPS does not replace the list (' + $('#nutrwbody span').text() + ', selected: ' + $('#nutrwups').val() + ')');
    $('#nutrwups').val('ups2');
    $('#nutrwbody .nutrwbutton').trigger('click'); run = reqs[reqs.length - 1];
    ok(run.data.action === 'set' && run.data.nutups === 'ups', 'variables: "Set" writes to the UPS its row came from (' + run.data.nutups + ')');

    // a command from the list: its request gets an answer, or fails without one
    const state = () => $('#nutcmd-1').val() + ', confirm box ' + ($('#nutcmd-1-cb').prop('disabled') ? 'off' : 'on');
    const send = () => { $('#nutcmd-1-cb').prop('checked', true).trigger('change'); $('#nutcmd-1').trigger('click'); return reqs[reqs.length - 1]; };
    run = send();
    ok(field(run.data, 'nutcmdname') === 'test.battery.start' && /Please wait/.test(state()), 'command control: "Execute Command" sends the command and shows "Please wait..." (' + state() + ')');
    run.answer({ success: { response: 'OK' } });
    ok(state() === 'Execute Command, confirm box on', 'command control: after the answer the buttons are back (' + state() + ')');
    run = send(); const nsw = p.swals.length;
    run.failed();
    ok(state() === 'Execute Command, confirm box on', 'command: when the request fails the buttons do not stay on "Please wait..." (' + state() + ')');
    ok(p.swals.length > nsw && /request failed/.test(p.swals[p.swals.length - 1]), 'command: and the page says that the request failed');
    p.w.close();
}

async function editor() {
    const html = '<form id="editform"><input id="editfile" type="text" name="editfile" value=""><textarea id="editdata" name="editdata"></textarea>' +
        '<input type="hidden" name="commit" value="1"><input type="button" value="Save" id="btnSubmit"><input type="button" value="Cancel" id="btnCancel"></form>';
    const p = await page(html, pageScript(P + '/NUTEditor.page'));
    const { $, reqs, swals } = p;
    const loads = () => reqs.filter((r) => /nut_edit/.test(r.url));
    const saves = () => reqs.filter((r) => /nut_save/.test(r.url));
    const off = () => $('#btnSubmit').prop('disabled');
    const pick = (f) => { $('#editfile').val(f).trigger('change'); return loads().pop(); };
    const click = () => { const n = saves().length; $('#btnSubmit').trigger('click'); return saves().length > n ? saves().pop() : null; };
    const sent = (s) => s ? field(s.data, 'editfile') + ' <- ' + JSON.stringify(field(s.data, 'editdata')) : 'nothing';

    ok(loads().length === 1 && loads()[0].data.editfile === '/etc/nut/ups.conf', 'editor control: the page loads ups.conf first');
    let s = click();
    ok(off() && !s, 'editor: Save is off and sends nothing before the first file has arrived (sent: ' + sent(s) + ')');
    if (s) s.answer({ success: true, saved: 'x' });
    loads()[0].answer('UPS-CONF');
    s = click();
    ok(s && sent(s) === '/etc/nut/ups.conf <- "UPS-CONF"', 'editor control: Save sends the loaded file with the editor text (' + sent(s) + ')');
    ok(off(), 'editor: Save is off while a save is running');
    s.answer({ success: true, saved: '/etc/nut/ups.conf' });
    ok(!off() && /Saved/.test(swals[swals.length - 1] || ''), 'editor control: after the answer Save is on again and the result is shown');

    // another file is picked; its contents are still on their way and the editor still shows ups.conf
    const l = pick('/etc/nut/upsd.conf');
    s = click();
    ok(!s, 'editor: Save sends nothing while the picked file is still loading (sent: ' + sent(s) + ')');
    if (s) s.answer({ success: true, saved: 'x' });
    l.answer('UPSD-CONF');
    // two files picked quickly, the answer for the first arrives last
    const la = pick('/etc/nut/upsmon.conf'), lb = pick('/etc/nut/upsd.users');
    lb.answer('UPSD-USERS'); la.answer('UPSMON-CONF');
    s = click();
    ok(s && sent(s) === '/etc/nut/upsd.users <- "UPSD-USERS"', 'editor: after answers in the wrong order Save sends the picked file with its own text (' + sent(s) + ')');
    if (s) s.answer({ success: true, saved: 'x' });
    // a file that cannot be loaded
    const lf = pick('/etc/nut/gone.conf'); const n = swals.length;
    lf.failed();
    s = click();
    ok(!s && off(), 'editor: after a failed load Save is off and sends nothing (sent: ' + sent(s) + ')');
    ok(swals.length > n && /could not be loaded/.test(swals[swals.length - 1]), 'editor: and the page says the file could not be loaded');
    if (s) s.answer({ success: true, saved: 'x' });
    // a save whose request fails
    pick('/etc/nut/ups.conf').answer('UPS-CONF');
    s = click(); const m = swals.length;
    if (s) s.failed();
    ok(swals.length > m && /may not have been saved/.test(swals[swals.length - 1]) && !off(), 'editor: a save request that fails is reported and Save comes back on');
    // the field holds another name than the file in the editor (typed, no change event yet)
    $('#editfile').val('/etc/nut/upsmon.conf');
    s = click();
    ok(s && sent(s) === '/etc/nut/ups.conf <- "UPS-CONF"', 'editor: Save sends the picked file that is loaded, not a name put into the field since (' + sent(s) + ')');
    if (s) s.answer({ success: true, saved: 'x' });
    p.w.close();
}

async function resume() {
    const dom = new JSDOM('<!DOCTYPE html><body></body>', { runScripts: 'outside-only', pretendToBeVisual: true });
    const w = dom.window;
    let hidden = true, polls = 0;
    Object.defineProperty(w.document, 'hidden', { get: () => hidden, configurable: true });
    w.eval(fs.readFileSync(P + '/js/nut-dw.js', 'utf8'));
    // a poll as the pages write it: skipped while hidden, re-armed only when its answer is in (here: after 400 ms)
    function poll() {
        if (w.nutSkipIfHidden('t', poll, 200)) return;
        polls++;
        setTimeout(() => w.nutSchedule('t', poll, 200), 400);
    }
    poll();                                             // hidden: skipped, next try in 200 ms
    await tick(100);
    ok(polls === 0, 'resume control: a hidden tab does not poll');
    hidden = false; w.document.dispatchEvent(new w.Event('visibilitychange'));
    ok(polls === 1, 'resume control: the poll runs as soon as the tab is visible again');
    await tick(250);                                    // the timer armed by the skip would have fired by now
    ok(polls === 1, 'resume: no second poll starts while the first one waits for its answer (polls: ' + polls + ')');
    await tick(450);
    ok(polls >= 2, 'resume control: polling goes on after the answer (polls: ' + polls + ')');
    w.clearTimeout(w.timers.t); w.close();
}

(async () => {
    for (const part of [commands, editor, resume]) {
        try { await part(); } catch (e) { ok(false, part.name + ': the test stopped: ' + (e && e.stack || e).toString().split('\n').slice(0, 3).join(' | ')); }
    }
    console.log(fail ? 'FAILED' : 'ALL PASSED');
    process.exit(fail);
})();
