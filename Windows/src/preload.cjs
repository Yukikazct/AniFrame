const { contextBridge, ipcRenderer, webUtils } = require('electron')
const api = {}
for (const name of ['init','chooseFiles','save','openData','openExternal','titleBar','search','details',
  'catalog','week','resolve','danmuSearch','danmuXML','validAPI']) {
  api[name] = (...args) => ipcRenderer.invoke('af:'+name,...args)
}
api.dropFiles = files => ipcRenderer.invoke('af:local',files.map(file=>webUtils.getPathForFile(file)))
api.report = message => window.dispatchEvent(new CustomEvent('af-toast',{detail:String(message)}))
api.onOpen = callback => ipcRenderer.on('af:open',(_,files)=>callback(files))
contextBridge.exposeInMainWorld('api',api)
