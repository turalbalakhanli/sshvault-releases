const koffi = require(__dirname + '/res/app.asar/node_modules/koffi'); const u = koffi.load('user32.dll');
const kb = u.func('keybd_event', 'void', ['uint8_t', 'uint8_t', 'uint32_t', 'uintptr_t']); const map = u.func('MapVirtualKeyW', 'uint32_t', ['uint32_t', 'uint32_t']);
(async () => { for (const [vk, d] of JSON.parse(process.argv[2])) { kb(vk, map(vk, 0), (vk === 0x5b ? 1 : 0) | (d ? 0 : 2), 0); await new Promise((r) => setTimeout(r, 60)); } })();
