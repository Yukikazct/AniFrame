import fs from 'node:fs'
import path from 'node:path'
import {execFileSync} from 'node:child_process'

process.chdir(import.meta.dirname)
if (process.platform !== 'win32' || process.arch !== 'x64') throw new Error('请使用 Windows 和 x64 Node.js')
const source = 'dist/AniFrame-Windows-x64'
const {version} = JSON.parse(fs.readFileSync('package.json','utf8'))
const packaged = JSON.parse(fs.readFileSync(source+'/resources/app/package.json','utf8'))
if (!/^\d+\.\d+\.\d+$/.test(version) || version !== packaged.version) throw new Error('请先重新打包应用')

// Uninstall exactly the files shipped in this release. Never recursively
// remove an installation directory, which may contain a user's own files.
const commands = []
function manifest(directory) {
  for (const entry of fs.readdirSync(path.join(source,directory),{withFileTypes:true})) {
    if (entry.isSymbolicLink() || /["$\r\n]/.test(entry.name)) throw new Error('无效的安装文件名')
    const file = path.join(directory,entry.name)
    if (entry.isDirectory()) {
      manifest(file)
      commands.push('RMDir "$INSTDIR\\'+file+'"')
    } else {
      commands.push('Delete "$INSTDIR\\'+file+'"')
    }
  }
}
manifest('')
fs.writeFileSync('dist/remove-files.nsh','\uFEFF'+commands.join('\r\n')+'\r\n')
const makensis = process.env.MAKENSIS || 'makensis.exe'
execFileSync(makensis,['/INPUTCHARSET','UTF8','/V3','/DVERSION='+version,'installer.nsi'],
  {stdio:'inherit',windowsHide:true})
