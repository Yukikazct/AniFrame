const {app, BrowserWindow, Menu, dialog, shell, ipcMain, session} = require('electron')
const fs = require('node:fs')
const path = require('node:path')
const {pathToFileURL} = require('node:url')
const providers = require('./providers.cjs')
const featured = require('../.generated/selection.json')
const html = path.join(__dirname,'index.html')
const extensions = ['mp4','m4v','mov','webm','mkv','ogv']
const titleStyle = (dark,playing) => ({
  color:playing?'#18191f':dark?'#191a1f':'#ffffff',
  symbolColor:dark||playing?'#f7f7fa':'#424450',height:40
})
function localVideos(files) {
  return [...new Set(files)].filter(file=>typeof file==='string' && /^[a-z]:[\\/]/i.test(file) &&
    extensions.includes(path.extname(file).slice(1).toLowerCase()) && fs.statSync(file,{throwIfNoEntry:false})?.isFile())
    .sort((a,b)=>path.basename(a).localeCompare(path.basename(b),'zh-CN',{numeric:true}))
    .map(file=>({url:pathToFileURL(file).href,name:path.basename(file),folder:path.basename(path.dirname(file))}))
}

app.setName('AniFrame')
app.setAppUserModelId('com.yukikazct.aniframe')
let win
let pending = []
if (!app.requestSingleInstanceLock()) {
  app.quit()
} else {
  pending = localVideos(process.argv.slice(app.isPackaged?1:2))
  app.on('second-instance',(_,argv)=>{
    if (win?.isMinimized()) win.restore()
    win?.focus()
    const videos = localVideos(argv.slice(app.isPackaged?1:2))
    if (win && !win.webContents.isLoading()) win.webContents.send('af:open',videos)
    else pending.push(...videos)
  })
  app.whenReady().then(start)
}
app.on('window-all-closed',()=>app.quit())

function start(){
  const library = path.join(app.getPath('userData'),'library.json')
  let warning = ''
  function load(){
    if (!fs.existsSync(library)) return {}
    try {
      const data = JSON.parse(fs.readFileSync(library,'utf8'))
      if (!data || typeof data !== 'object' || Array.isArray(data)) throw new Error()
      return data
    } catch {
      fs.copyFileSync(library,library+'.'+Date.now()+'.backup')
      warning='本地记录读取失败，已在数据目录备份原文件'
      return {}
    }
  }
  function save(data){
    const text = JSON.stringify(data)
    if (text.length>64*1024*1024) throw new Error('记录过大，请清理部分播放历史')
    fs.writeFileSync(library+'.tmp',text,'utf8')
    fs.renameSync(library+'.tmp',library)
  }
  const actions = {
    init:()=>({library:load(),warning,featured,sites:providers.sites,version:app.getVersion(),files:pending.splice(0)}),
    save, local:localVideos,
    chooseFiles:async()=>localVideos((await dialog.showOpenDialog(win,{
      title:'打开本地视频',properties:['openFile','multiSelections'],filters:[{name:'视频文件',extensions}]
    })).filePaths),
    openData:()=>shell.openPath(app.getPath('userData')),
    openExternal:value=>{
      const u = new URL(value)
      if (u.protocol==='https:' && !u.username && !u.password && /(^|\.)bilibili\.com$/i.test(u.hostname)) return shell.openExternal(u.href)
      throw new Error('仅支持打开哔哩哔哩页面')
    },
    titleBar:(dark,playing)=>win.setTitleBarOverlay(titleStyle(dark,playing))
  }
  for(const name of ['search','details','catalog','week','resolve','danmuSearch','danmuXML','validAPI']) actions[name]=providers[name]
  for(const [name,action] of Object.entries(actions)){
    ipcMain.handle('af:'+name,(event,...args)=>{
      if (event.senderFrame!==win.webContents.mainFrame || event.senderFrame.url!==pathToFileURL(html).href)
        throw new Error('未知窗口')
      return action(...args)
    })
  }
  Menu.setApplicationMenu(null)
  const ses = session.defaultSession
  const allowed = (wc,permission)=>permission==='fullscreen' && wc===win?.webContents && wc.getURL()===pathToFileURL(html).href
  ses.setPermissionRequestHandler((wc,permission,reply)=>reply(allowed(wc,permission)))
  ses.setPermissionCheckHandler(allowed)
  ses.on('will-download',event=>event.preventDefault())
  // Anonymous media requests only. The renderer never loads external webpages or third-party scripts.
  const filter = {urls:['https://*/*']}
  ses.webRequest.onBeforeSendHeaders(filter,(req,reply)=>{
    const headers = req.requestHeaders
    for(const key of Object.keys(headers)) if (/^(cookie|authorization|referer)$/i.test(key)) delete headers[key]
    if (/(^|\.)(bilivideo\.(com|cn)|bilibili\.com|hdslb\.com)$/i.test(new URL(req.url).hostname))
      headers.Referer='https://www.bilibili.com/'
    reply({requestHeaders:headers})
  })
  ses.webRequest.onHeadersReceived(filter,(req,reply)=>{
    const headers = req.responseHeaders||{}
    const media = req.resourceType==='xhr' && req.webContentsId===win?.webContents.id
    for(const key of Object.keys(headers)){
      if (/^set-cookie$/i.test(key) || (media && /^access-control-allow-origin$/i.test(key))) delete headers[key]
    }
    if (media) headers['Access-Control-Allow-Origin']=['*']
    reply({responseHeaders:headers})
  })
  win = new BrowserWindow({
    title:'AniFrame',width:1280,height:850,minWidth:960,minHeight:640,show:false,
    titleBarStyle:'hidden',titleBarOverlay:titleStyle(false,false),backgroundColor:'#ffffff',
    icon:path.join(__dirname,'../.generated/AniFrame.ico'),
    webPreferences:{preload:path.join(__dirname,'preload.cjs'),contextIsolation:true,sandbox:true,
      nodeIntegration:false,webSecurity:true,autoplayPolicy:'no-user-gesture-required'}
  })
  win.webContents.setWindowOpenHandler(()=>({action:'deny'}))
  win.webContents.on('will-navigate',event=>event.preventDefault())
  win.once('ready-to-show',()=>win.show())
  win.loadFile(html)
}
