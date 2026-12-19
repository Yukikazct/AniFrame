// Keep canonical keys compatible with the Swift library and season matching.
const aliases = new Map([
  ['charlotte', '夏洛特'], ['路人超能100(灵能百分百)', '灵能百分百'],
  ['overlord ⅲ', '不死者之王第三季'], ['darker than black -流星的双子-', '黑之契约者2'],
  ['辉夜大小姐想让我告白？～天才们的恋爱头脑战～', '辉夜大小姐想让我告白：天才们的恋爱头脑战第二季'],
  ['辉夜大小姐想让我告白～天才们的恋爱头脑战～', '辉夜大小姐想让我告白']
]);
const numerals = '〇一二三四五六七八九十';
const numeral = n => numerals[+n] || n;
const normalize = text => text.normalize('NFKC').toLowerCase().replace(/[^\p{L}\p{N}]/gu, '');
function webQuery(title) { return aliases.get(title.trim().toLowerCase()) || title.trim().replace(/^[!！。]+|[!！。]+$/g, ''); }
function titleKey(title) {
  const key = normalize(webQuery(title)).replace(/第(10|[1-9])季/g, (_, n) => '第' + numeral(n) + '季').replace(/第一季$/, '');
  return extraAliases.get(key) || key || title;
}
const extraAliases = new Map([
  ['charlotte夏洛特', '夏洛特'], ['路人超能100', '灵能百分百'], ['黑之契约者2流星的双子', '黑之契约者2'],
  ['辉夜大小姐想让我告白天才们的恋爱头脑战', '辉夜大小姐想让我告白']
]);
export {normalize,webQuery,titleKey,numeral}
