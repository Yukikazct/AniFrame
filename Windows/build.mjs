import fs from 'node:fs'
import path from 'node:path'
import { createRequire } from 'node:module'
import { execFileSync } from 'node:child_process'
import pngToIco from 'png-to-ico'
import { NtExecutable, NtExecutableResource, Resource, Data } from 'resedit'

process.chdir(import.meta.dirname)
const require = createRequire(import.meta.url)
const { productName, name, version, main, type } = require('./package.json')
const base = path.resolve('.generated')
fs.mkdirSync(base, {recursive:true})
for (const file of ['Mark.png','selection.json']) {
  fs.copyFileSync('../Resources/' + file, path.join(base,file))
}
fs.writeFileSync(path.join(base, 'AniFrame.ico'), await pngToIco('../Resources/Mark.png'))
fs.copyFileSync('node_modules/hls.js/dist/hls.min.js', path.join(base, 'hls.min.js'))
const glyphs = {}
for (const id of ('house layout-grid calendar-days heart star history settings chevron-left chevron-right chevron-down folder-open ' +
  'search flame trophy plus play sparkles check x clock refresh-cw sliders-horizontal trash-2 film lock-keyhole ' +
  'circle-play list-video calendar-check tv-minimal monitor-play cloud-off circle-alert message-square-text ' +
  'arrow-up-right clapperboard library-big folder settings-2 list-filter bookmark headphones radio timer ' +
  'pause skip-forward panel-right volume-2 volume-x maximize minimize captions audio-lines square-pen folder-heart circle-help video sun moon monitor rotate-ccw ellipsis info circle-x').split(' ')) {
  const svg = fs.readFileSync('node_modules/lucide-static/icons/'+id+'.svg','utf8')
  glyphs[id] = svg.match(/<svg[^>]*>([\s\S]*)<\/svg>/)[1].trim()
}
fs.writeFileSync(path.join(base, 'icons.js'), 'export default '+JSON.stringify(glyphs))
for (const module of ['lucide-static','hls.js']) {
  fs.copyFileSync('node_modules/'+module+'/LICENSE', path.join(base, module+'-LICENSE.txt'))
}

if (process.argv[2] === 'package') {
  if (process.platform !== 'win32' || process.arch !== 'x64') throw new Error('请使用 Windows 和 x64 Node.js 打包')
  const exe = require('electron')
  const folder = 'AniFrame-Windows-x64'
  const destination = path.resolve('dist', folder)
  // Only replace the generated application folder, never follow a junction.
  for (const target of [path.dirname(destination),destination]) {
    if (fs.existsSync(target) && fs.lstatSync(target).isSymbolicLink()) throw new Error('请使用普通目录打包')
  }
  fs.rmSync(destination, {force:true,recursive:true})
  fs.cpSync(path.dirname(exe),destination,{recursive:true,filter:entry=>
    !['electron.exe','default_app.asar'].includes(path.basename(entry)) &&
    (!entry.endsWith('.pak') || path.basename(path.dirname(entry)) !== 'locales' ||
      /^(zh-CN|zh-TW|en-US)\.pak$/.test(path.basename(entry)))})
  const app = path.join(destination,'resources','app')
  fs.mkdirSync(app,{recursive:true})
  for (const src of ['src','.generated']) fs.cpSync(src,path.join(app,src),{recursive:true})
  fs.writeFileSync(path.join(app,'package.json'),JSON.stringify({productName, name, version, main, type}))
  fs.copyFileSync('使用说明.txt',path.join(destination,'使用说明.txt'))

  const file = NtExecutable.from(fs.readFileSync(exe), {ignoreCert:true})
  const resources = NtExecutableResource.from(file)
  const icons = Data.IconFile.from(fs.readFileSync(path.join(base,'AniFrame.ico'))).icons.map(i=>i.data)
  const group = Resource.IconGroupEntry.fromEntries(resources.entries)[0]
  Resource.IconGroupEntry.replaceIconsForResource(resources.entries,group.id,group.lang,icons)
  const info = Resource.VersionInfo.fromEntries(resources.entries)[0]
  const build = '4'
  info.setFileVersion(version+'.'+build)
  info.setProductVersion(version)
  for (const locale of info.getAllLanguagesForStringValues()) {
    info.setStringValues(locale, {FileDescription:productName, ProductName:productName, InternalName:productName,
      CompanyName:productName, OriginalFilename:productName+'.exe', FileVersion:version+'.'+build, ProductVersion:version})
  }
  info.outputToResourceEntries(resources.entries)
  resources.outputResource(file)
  fs.writeFileSync(path.join(destination,productName+'.exe'),Buffer.from(file.generate()))
  console.log(destination)
  execFileSync('tar.exe',['-a','-cf',folder+'.zip',folder],{cwd:'dist',windowsHide:true})
  console.log(path.resolve('dist',folder+'.zip'))
}
