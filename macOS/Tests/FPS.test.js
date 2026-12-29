// Exercise the offline chart and its controls without creating a browser window.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const page = path.resolve(process.argv[2] ?? path.join(__dirname, '../scripts/FPS.html'));
const html = fs.readFileSync(page, 'utf8');
const elements = {};
function element() {
    return {
        children: [], value: '0', clientWidth: 400, hidden: false,
        append(b) { this.children.push(b); },
        setAttribute(k, v) { this[k] = v; }
    };
}
for (const match of html.matchAll(/id="([a-z0-9-]+)"/g)) elements[match[1]] = element();
const context = {
    document: {
        getElementById(id) { assert.ok(elements[id], id); return elements[id]; },
        createElement: element
    }
};
vm.runInNewContext(html.split('<script>')[1].split('</script>')[0], context);
const buttons = elements.scenes.children;
const count = buttons.length;
const header = 'frame,update,render\n';

function testChart(seconds) {
    assert.doesNotMatch(elements.plot.innerHTML, /undefined|Infinity|NaN/);
    assert.equal(Number(elements.sec.max), seconds - 1);
    for (let i = 0; i < seconds; ++i) {
        elements.sec.value = String(i);
        elements.sec.oninput();
        assert.ok(elements.detail.textContent.startsWith(i + '–'));
        assert.ok(elements.detail.textContent.includes('FPS'));
        if (!elements.cpu.hidden) assert.match(elements.cpu.textContent, /CPU/);
    }
    for (const offsetX of [-1, 0, 1, 200, 399, 400, 401]) {
        elements.sec.onpointermove({pointerType: 'mouse', offsetX});
        assert.ok(Number(elements.sec.value) >= 0 && Number(elements.sec.value) < seconds);
    }
}

async function test() {
    const durations = [];
    for (const button of buttons) {
        button.onclick();
        assert.equal(elements.file.hidden, false);
        const file = path.join(path.dirname(page), elements.file.href);
        const {total, bins} = context.parseCSV(fs.readFileSync(file, 'utf8'), 'test');
        durations.push(bins.length);
        testChart(bins.length);
        for (const metric of ['fps', 'median', 'p95', 'p99']) {
            assert.ok(Math.abs(Number(elements[metric].textContent.replace(',', '.')) - total[metric]) <= 0.00501);
        }
    }
    const file = (text, name = 'Отчёт.csv') => ({name, text: async () => text, size: text.length});
    for (const seconds of [5, 24, 60, 300, 5]) {
        const data = header + '10,2,8\n15,3,12\n25,4,21\n'.repeat(seconds * 20);
        await context.loadFile(file(data, '<sample>.csv'));
        assert.equal(buttons.length, count + 1);
        assert.equal(buttons[count].textContent, '<sample>.csv');
        assert.equal(elements.fps.textContent, '60,00');
        assert.equal(elements.p95.textContent, '25,00');
        assert.equal(elements.method.hidden, true);
        assert.equal(elements.file.hidden, true);
        assert.equal(elements.cpu.hidden, true);
        testChart(seconds);
    }
    for (const invalid of ['', 'bad header', header, ...['NaN,0,1', '0,1,1', '16,,10', '1,1,-1', '400000,0,0'].map(t => header + t)]) {
        await context.loadFile(file(invalid));
        assert.ok(elements.message.textContent);
        assert.equal(elements.fps.textContent, '60,00');
    }
    await context.loadFile(file(header + '5000,1000,4000'));
    assert.doesNotMatch(elements.plot.innerHTML, /NaN|Infinity|undefined/);
    elements.sec.value = '0';
    elements.sec.oninput();
    assert.match(elements.detail.textContent, /Нет замеров/);
    if (count) {
        buttons[0].onclick();
        testChart(durations[0]);
        assert.equal(elements.settings.hidden, false);
    }
    console.log('OK ·', count, 'bundled charts, CSV import, time ranges, controls, invalid data');
}
test().catch(error => { console.error(error); process.exitCode = 1; });
