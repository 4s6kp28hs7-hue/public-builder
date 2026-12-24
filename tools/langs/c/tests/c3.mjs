// What a program asks is shown before its answer: node c3.mjs <lab> <@yowasp/clang> <__idle_eh> (see ../../web.mjs)
const { run, show, close } = await import('../../web.mjs'), { build } = await import('./build.mjs');
const T = async (n, f, a, debug) => {
  console.log('== ' + n + (debug ? ' (debug)' : ''));
  const b = await build(process.argv[3], process.argv[4], f, Object.keys(f), undefined, debug);
  if (!b.wasm) { console.log(b.diag); return; }
  show(await run({ wasm: Buffer.from(b.wasm).toString('base64'), file: Object.keys(f)[0], debug: debug ? { bps: { x: [1] } } : null }, f, '', a));
};
for (const d of [false, true]) {
  await T('scanf', { 'a.c': '#include <stdio.h>\nint main(void) { int n, m; printf("Un numero: "); scanf("%d", &n); printf("Un altro: "); scanf("%d", &m); printf("%d\\n", n + m); char s[20]; printf("Nome? "); fgets(s, 20, stdin); fgets(s, 20, stdin); printf("ciao %s", s); }' }, ['1', '2', 'Ada'], d);
  await T('cin', { 'a.cpp': '#include <iostream>\n#include <cstdio>\nint main() { int n; std::cout << "n: "; std::cin >> n; printf("m: "); int m; std::cin >> m; std::cout << n * m << std::endl; }' }, ['3', '4'], d);
}
await close();
