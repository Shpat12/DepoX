// Pjesët e përbashkëta të dokumenteve për ATK-në: stilet, tabelat, pamjet dhe vendet bosh (të verdha).
const fs = require('fs'), path = require('path');
const { Document, Packer, Paragraph, TextRun, Table, TableRow, TableCell, WidthType, ShadingType, BorderStyle, AlignmentType, HeadingLevel, LevelFormat, ImageRun, Header, Footer, PageNumber, VerticalAlign, BookmarkStart, BookmarkEnd, InternalHyperlink, TabStopType, LeaderType } = require('docx');
const FONT = 'Arial', GREEN = '0D4F40', GREY = '5B6863', LINE = 'CFD8D3', W = 9640; // gjerësia e tekstit në A4 me skaje 2 cm
const IMG = process.env.PAMJET;

/** «**trashë**» dhe «[[bosh]]»: vendi që plotësohet del i verdhë. */
function runs(text, o = {}) {
  return text.split(/(\*\*.+?\*\*|\[\[.+?\]\])/).filter(Boolean).map((t) =>
    t.startsWith('**') ? new TextRun({ text: t.slice(2, -2), bold: true, ...o }) : t.startsWith('[[') ? new TextRun({ text: `[${t.slice(2, -2)}]`, shading: { type: ShadingType.CLEAR, fill: 'FFF176' }, ...o }) : new TextRun({ text: t, ...o }));
}
const p = (t, o = {}) => new Paragraph({ children: runs(t, o.run), spacing: { after: 120, line: 276 }, ...o.p });
const heads = [];
const h1 = (t) => { const id = `k${heads.length}`; heads.push([id, t]); return new Paragraph({ heading: HeadingLevel.HEADING_1, pageBreakBefore: heads.length === 1, children: [new BookmarkStart(id, heads.length), new TextRun(t), new BookmarkEnd(heads.length)] }); };
const h2 = (t) => new Paragraph({ heading: HeadingLevel.HEADING_2, children: [new TextRun(t)] });
const ul = (l) => l.map((t) => new Paragraph({ numbering: { reference: 'pika', level: 0 }, children: runs(t), spacing: { after: 70, line: 266 } }));
let lists = 0;
const ol = (l) => { const instance = ++lists; return l.map((t) => new Paragraph({ numbering: { reference: 'hapat', level: 0, instance }, children: runs(t), spacing: { after: 80, line: 266 } })); };
const note = (t, bad) => new Paragraph({ children: runs(t), spacing: { before: 100, after: 160, line: 266 }, indent: { left: 160, right: 120 }, shading: { type: ShadingType.CLEAR, fill: bad ? 'FDECEB' : 'EEF5F1' }, border: { left: { style: BorderStyle.SINGLE, size: 24, color: bad ? 'B3261E' : GREEN, space: 8 } } });

function size(name) { const b = fs.readFileSync(path.join(IMG, name + '.png')); return { b, w: b.readUInt32BE(16), h: b.readUInt32BE(20) }; }
/** cm: gjerësia në letër. */
function pic(name, cm, alt) {
  const { b, w, h } = size(name), px = (cm / 2.54) * 96;
  return new ImageRun({ type: 'png', data: b, transformation: { width: Math.round(px), height: Math.round((px * h) / w) }, altText: { title: alt, description: alt, name } });
}
const caption = (t) => new Paragraph({ alignment: AlignmentType.CENTER, spacing: { after: 200 }, children: [new TextRun({ text: t, size: 18, color: GREY })] });
const img = (name, cm, alt) => [new Paragraph({ alignment: AlignmentType.CENTER, keepNext: true, spacing: { before: 100, after: 60 }, children: [pic(name, cm, alt)] }), caption(alt)];
const none = { style: BorderStyle.NONE, size: 0, color: 'FFFFFF' }, off = { top: none, bottom: none, left: none, right: none, insideHorizontal: none, insideVertical: none };
/** Disa pamje pranë njëra-tjetrës: [emri, cm, teksti]. */
function side(...l) {
  const w = Math.floor(W / l.length);
  return [new Table({ width: { size: w * l.length, type: WidthType.DXA }, columnWidths: l.map(() => w), borders: off, rows: [new TableRow({ cantSplit: true, children: l.map(([n, cm, t]) => new TableCell({ width: { size: w, type: WidthType.DXA }, borders: { top: none, bottom: none, left: none, right: none }, margins: { left: 60, right: 60 }, children: [new Paragraph({ alignment: AlignmentType.CENTER, spacing: { before: 80, after: 60 }, children: [pic(n, cm, t)] }), new Paragraph({ alignment: AlignmentType.CENTER, spacing: { after: 160 }, children: [new TextRun({ text: t, size: 18, color: GREY })] })] })) })] })];
}
const edge = { style: BorderStyle.SINGLE, size: 4, color: LINE };
/** Tabelë: koka, rreshtat dhe gjerësitë e kolonave (mblidhen në 100). */
function table(head, rows, parts, o = {}) {
  const cw = parts.map((x) => Math.floor((W * x) / 100)), total = cw.reduce((a, b) => a + b, 0);
  const cell = (t, i, top) => new TableCell({ width: { size: cw[i], type: WidthType.DXA }, verticalAlign: VerticalAlign.CENTER, margins: { top: 70, bottom: 70, left: 110, right: 110 }, borders: { top: edge, bottom: edge, left: edge, right: edge }, shading: top ? { type: ShadingType.CLEAR, fill: GREEN } : i === 0 && o.label ? { type: ShadingType.CLEAR, fill: 'EEF5F1' } : undefined,
    children: String(t).split('|').map((x) => new Paragraph({ spacing: { after: 0, line: 252 }, children: runs(x, { size: 20, ...(top ? { bold: true, color: 'FFFFFF' } : {}) }) })) });
  return [new Table({ width: { size: total, type: WidthType.DXA }, columnWidths: cw, rows: [...(head ? [new TableRow({ tableHeader: true, cantSplit: true, children: head.map((t, i) => cell(t, i, true)) })] : []), ...rows.map((r) => new TableRow({ cantSplit: true, children: r.map((t, i) => cell(t, i)) }))] }), new Paragraph({ spacing: { after: 60 }, children: [new TextRun({ text: ' ', size: 10 })] })];
}
function cover(title, sub, rows) {
  const line = (t, o, before = 0, after = 120) => new Paragraph({ spacing: { before, after }, children: [new TextRun({ text: t, ...o })] });
  return [line('MarketetOS', { size: 30, bold: true, color: GREEN }, 1900, 700), new Paragraph({ heading: HeadingLevel.TITLE, children: [new TextRun(title)] }), line(sub, { size: 28, color: GREY }, 0, 1300), ...table(null, rows, [34, 66], { label: true })];
}
/** Përmbajtja shkruhet me numra të gatshëm, që të shihet në çdo program; numrat vijnë nga PDF-ja e ndërtimit të parë (FAQET). */
function contents() {
  const at = process.env.FAQET ? JSON.parse(fs.readFileSync(process.env.FAQET)) : {};
  return [new Paragraph({ pageBreakBefore: true, spacing: { after: 220 }, children: [new TextRun({ text: 'Përmbajtja', size: 32, bold: true, color: GREEN })] }),
    ...heads.map(([id, t]) => new Paragraph({ spacing: { after: 110 }, tabStops: [{ type: TabStopType.RIGHT, position: W - 20, leader: LeaderType.DOT }], children: [new InternalHyperlink({ anchor: id, children: [new TextRun({ text: t }), new TextRun(`\t${at[t] ?? ''}`)] })] }))];
}

function write(file, title, first, children) {
  children = [...first, ...contents(), ...children];
  const head = (s, color, before, after) => ({ run: { font: FONT, size: s, bold: true, color }, paragraph: { spacing: { before, after }, keepNext: true } });
  const doc = new Document({
    title, creator: 'MarketetOS', description: title, features: { updateFields: false },
    styles: { paragraphStyles: [{ id: 'Fundi', name: 'Fundi', basedOn: 'Normal', run: { size: 17, color: GREY } }], default: { document: { run: { font: FONT, size: 22, language: { value: 'sq-AL' } } }, title: head(52, '14201C', 0, 160), heading1: head(32, GREEN, 420, 160), heading2: head(25, '14201C', 260, 110) } },
    numbering: { config: [
      { reference: 'pika', levels: [{ level: 0, format: LevelFormat.BULLET, text: '•', alignment: AlignmentType.LEFT, style: { paragraph: { indent: { left: 460, hanging: 260 } } } }] },
      { reference: 'hapat', levels: [{ level: 0, format: LevelFormat.DECIMAL, text: '%1.', alignment: AlignmentType.LEFT, style: { paragraph: { indent: { left: 520, hanging: 380 } }, run: { bold: true, color: GREEN } } }] },
    ] },
    sections: [{
      properties: { titlePage: true, page: { size: { width: 11906, height: 16838 }, margin: { top: 1130, bottom: 1130, left: 1133, right: 1133 } } },
      headers: { default: new Header({ children: [new Paragraph({ spacing: { after: 160 }, border: { bottom: { style: BorderStyle.SINGLE, size: 4, color: LINE, space: 4 } }, children: [new TextRun({ text: title, size: 17, color: GREY })] })] }), first: new Header({ children: [new Paragraph('')] }) },
      footers: { default: new Footer({ children: [new Paragraph({ style: 'Fundi', alignment: AlignmentType.RIGHT, children: [new TextRun({ size: 17, color: GREY, text: 'Faqja ' }), ...[PageNumber.CURRENT, ' nga ', PageNumber.TOTAL_PAGES].map((x) => new TextRun({ size: 17, color: GREY, children: [x] }))] })] }), first: new Footer({ children: [new Paragraph('')] }) },
      children: children.flat(9),
    }],
  });
  return Packer.toBuffer(doc).then((b) => fs.writeFileSync(file, b));
}
module.exports = { p, h1, h2, ul, ol, note, img, side, table, cover, write };
