// Affiche le thème du défi de la semaine (même calcul que app.js : weekKey + weekTheme)
// Usage : node outils/theme-semaine.js [AAAA-MM-JJ]   (date facultative, sinon aujourd'hui)
const fs = require('fs'), path = require('path'), vm = require('vm');
const ctx = {}; vm.createContext(ctx);
vm.runInContext(fs.readFileSync(path.join(__dirname, '..', 'data.js'), 'utf8') + ';this.THEMES=THEMES;', ctx);
const THEMES = ctx.THEMES;
const at = process.argv[2] ? Date.parse(process.argv[2] + 'T16:00:00Z') : Date.now();
const d = new Date(at - 4 * 3600e3); d.setUTCDate(d.getUTCDate() - ((d.getUTCDay() + 6) % 7));
const week = d.toISOString().slice(0, 10);
function hashStr(str){let h=2166136261;for(const c of str){h^=c.charCodeAt(0);h=Math.imul(h,16777619);}return h>>>0;}
const act = THEMES.map((t,i)=>i).filter(i=>!THEMES[i].off&&!THEMES[i].kid);
const i = act[hashStr('semaine'+week) % act.length], t = THEMES[i];
const n = (t.a || []).length;
console.log(JSON.stringify({ semaine: week, theme: t.t, index: i, reponses: n, lien: 'https://jeukreyol.fr/tibac.html?utm_source=partage&utm_campaign=semaine#semaine' }, null, 1));
