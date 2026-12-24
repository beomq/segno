// Run from the separate npm working directory. Each file is one printed row.
const fs = require('node:fs');
const path = require('node:path');
const a = require(path.resolve('node_modules/@coderline/alphatab'));
const tunings = [[4, 'G2 D2 A1 E1'], [6, 'E4 B3 G3 D3 A2 E2']];
const profiles = { paired: a.StaveProfile.ScoreTab, score: a.StaveProfile.Score, tab: a.StaveProfile.Tab };
const patterns = {
    plain: {},
    span: { 1: 'ro', 6: 'rc 2' },
    both: { 1: 'ro', 3: 'rc 2', 4: 'ro', 7: 'rc 2' },
    inner: { 2: 'ro', 7: 'rc 2' }
};
const notes = ['1.1 2.2 3.3 0.4', '2.3 0.1 4.4 0.2', '3.1 2.3 3.2 1.3', '1.4 0.2 1.1 3.1'];

function render(strings, tuning, style, width, label, marks) {
    const settings = new a.Settings();
    settings.core.engine = 'svg';
    settings.core.enableLazyLoading = false;
    settings.display.staveProfile = profiles[style];
    settings.display.barsPerRow = 4;
    const tex = Array.from({ length: 8 }, (_, i) =>
        (marks[i + 1] ? '\\' + marks[i + 1] + ' ' : '') + notes[i % 4]
    ).join(' | ');
    const score = a.importer.ScoreLoader.loadAlphaTex('\\tuning ' + tuning + ' . ' + tex, settings);
    const renderer = new a.rendering.ScoreRenderer(settings);
    renderer.width = width;
    let row = 0;
    renderer.partialRenderFinished.on(event => {
        if (!event.renderResult.includes('class="at"')) return;
        const name = [style, strings, width, label, ++row].join('-');
        fs.writeFileSync('alpha/' + name + '.svg', event.renderResult);
    });
    renderer.error.on(error => { throw error; });
    renderer.renderScore(score, [0]);
    if (row !== 2) throw Error('Unexpected number of rows for ' + label);
}

fs.mkdirSync('alpha', { recursive: true });
for (const [strings, tuning] of tunings) {
    for (const style of Object.keys(profiles)) {
        for (const width of [760, 920, 1100, 1280, 1440]) {
            for (const [label, marks] of Object.entries(patterns)) {
                render(strings, tuning, style, width, label, marks);
            }
        }
    }
}
