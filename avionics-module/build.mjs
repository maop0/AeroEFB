import { rollup } from 'rollup';
import { mkdir, readFile, writeFile, stat } from 'node:fs/promises';
import { fileURLToPath } from 'node:url';

const root = new URL('../dist/aeroefb-avionics/',import.meta.url);
const app = 'html_ui/efb_ui/efb_apps/AeroEFB/';
const api = '@microsoft/msfs-efb-api';
const sdk = '@microsoft/msfs-sdk';
const bundle = await rollup({
    input: fileURLToPath(new URL('app.js',import.meta.url)), external:[sdk],
    treeshake:{propertyReadSideEffects:false, moduleSideEffects:false},
    plugins:[{name:'efb',resolveId(id){ if(id===api) return fileURLToPath(import.meta.resolve(api)); }}]
});
await mkdir(new URL(app,root),{recursive:true});
await bundle.write({format:'iife',globals:{[sdk]:'msfssdk'},file:fileURLToPath(new URL(app+'AeroEFB.js',root)),
    banner:'/*\n'+await readFile(new URL('NOTICE.txt',import.meta.url),'utf8')+'\n*/'});
await bundle.close();
await writeFile(new URL(app+'icon.svg',root),'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 64 64"><rect width="64" height="64" rx="14" fill="#0c1c2e"/><path d="M8 51L30 11H35L56 51L32 40ZM32 24L22 40L32 35L42 40Z" fill="#59deef" fill-rule="evenodd"/></svg>');
const content = [];
for(const path of [app+'AeroEFB.js',app+'icon.svg']){
    const info = await stat(new URL(path,root));
    content.push({path,size:info.size,date:Math.round((info.mtimeMs+11644473600000)*10000)});
}
const json = (file,data) => writeFile(new URL(file,root),JSON.stringify(data,null,2));
await json('manifest.json',{dependencies:[],content_type:'MISC',title:'AeroEFB Avionics',
    manufacturer:'AeroEFB',creator:'AeroEFB',package_version:'0.1.1',minimum_game_version:'1.9.0'});
await json('layout.json',{content});
