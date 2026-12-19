// Exercise a real window in a disposable profile. Online requests are opt-in.
import { _electron as electron } from 'playwright-core'
import {createRequire} from 'node:module'
import path from 'node:path'
import os from 'node:os'
import fs from 'node:fs'
import assert from 'node:assert/strict'

const root = process.env.QA_ROOT || os.tmpdir()
const profile = fs.mkdtempSync(path.join(root,'AniFrame-qa-'))
const online = process.argv.includes('--online')
const exe = process.env.ANIFRAME_EXE
const clip = process.env.QA_VIDEO
const require=createRequire(import.meta.url)
const problems=[]
let app, page

async function launch(files=[]){
  app=await electron.launch({executablePath:exe||require('electron'),args:[
    ...exe?[]:['.'],'--user-data-dir='+profile,'--mute-audio',...files
  ],timeout:20000})
  page=await app.firstWindow()
  page.on('pageerror',err=>{problems.push(err.message);console.error(err)})
  page.on('console',msg=>{if(msg.type()==='error'&&!/^Failed to load resource/.test(msg.text()))console.error(msg.text().slice(0,200))})
  page.setDefaultTimeout(18000)
  const actual = await app.evaluate(({app})=>app.getPath('userData'))
  assert.equal(path.resolve(actual),path.resolve(profile))
  assert.equal(await app.evaluate(({app})=>app.getVersion()),require('../package.json').version)
  await page.waitForSelector(files.length?'#player video':'.hero')
}
const click=sel=>page.locator(sel).first().click()
const shot=async name=>{
  if(process.env.QA_ROOT) await page.screenshot({path:path.join(root,name+'.png')})
}
const decoded=async()=>{
  await page.waitForFunction(()=>{
    const v=document.querySelector('#player video')
    return v?.videoWidth>0 && v.currentTime>.35 && !v.paused
  },null,{timeout:35000})
  console.log('Video frame',await page.locator('#player video').evaluate(v=>[v.videoWidth,v.videoHeight,v.currentTime]))
}
try{
  await launch()
  assert.equal(await page.locator('.tile').count(),26)
  await page.waitForTimeout(1500)
  await shot('welcome')
  await click('.hero [data-action=follow]')
  await click('#favorites')
  assert.equal(await page.locator('.tile').count(),1)
  await page.locator('.card').first().click({button:'right'})
  await click('.rv-stars [data-value="9"]')
  await page.fill('.rv textarea','测试记录')
  await click('.rv .primary')
  await click('.nav[data-v=ratings]')
  assert.match(await page.locator('.card').innerText(),/我评 9.0/)
  await click('.nav[data-v=settings]')
  await page.selectOption('#theme','dark')
  await shot('settings')
  await page.selectOption('#theme','light')
  await click('.nav[data-v=home]')
  await page.waitForTimeout(1300)
  await shot('home')
  console.log('Home and library OK. Loaded images',await page.locator('.art').evaluateAll(a=>a.filter(e=>e.naturalWidth).length))
  if(online){
    await click('.hero .primary')
    await page.waitForSelector('.episode')
    console.log('Sources',await page.locator('.source b').allTextContents(),'Episodes',await page.locator('.episode').count())
    await page.waitForFunction(()=>document.querySelector('.source small')?.textContent.includes('同季'),null,{timeout:19000})
    const measurements=await page.evaluate(()=>JSON.parse(localStorage.getItem('measuredSeasonQuality.v1'))||[])
    assert.ok(measurements.length)
    assert.ok(!JSON.stringify(measurements).includes('://'))
    console.log('Measured routes',measurements.map(([,entry])=>entry.height))
    await shot('detail')
    await click('[data-action=voices]')
    await page.waitForFunction(()=>!document.querySelector('.versions')?.textContent.includes('匹配相同季度'))
    console.log('Dubs',await page.locator('.versions').innerText())
    await click('#modal [data-action=cancel]')
    await click('[data-action=play]')
    await decoded()
    console.log(await page.locator('.afp-provider').textContent())
    await shot('online')
    await click('.afp-tracks')
    await page.waitForSelector('.tracks-panel')
    console.log('Quality choices',await page.locator('.afp-quality option').allTextContents())
    await shot('versions')
    await click('.tracks-close')
    if(process.argv.includes('--dub')){
      await click('.afp-play')
      await page.waitForFunction(()=>document.querySelector('video').paused)
      await page.locator('video').evaluate(v=>{v.currentTime=6})
      await page.waitForFunction(()=>!document.querySelector('video').seeking)
      await page.evaluate(()=>{
        const dataTransfer = new DataTransfer()
        dataTransfer.items.add(new File(['WEBVTT\n\n00:00.000 --> 10:00.000\n保留字幕\n'],'测试.vtt'))
        document.dispatchEvent(new DragEvent('drop',{dataTransfer}))
      })
      await page.waitForFunction(()=>document.querySelector('.tracks-overlay').textContent==='保留字幕')
      await click('.afp-tracks')
      await click('.tracks-delay [data-step="0.5"]')
      await click('.tracks-voices button:enabled')
      await page.waitForFunction(()=>document.querySelector('.afp-title').textContent.includes('中配版')&&document.querySelector('video').readyState>=2)
      await page.waitForFunction(()=>document.querySelector('video').currentTime>=5.8)
      assert.equal(await page.locator('video').evaluate(v=>v.paused),true)
      assert.equal(await page.locator('.tracks-overlay').textContent(),'保留字幕')
      assert.equal(await page.locator('.tracks-delay output').innerText(),'+0.5s')
      await shot('dub')
      await click('.afp-tracks')
      await click('.tracks-voices button:enabled')
      await page.waitForFunction(()=>!document.querySelector('.afp-title').textContent.includes('中配版')&&document.querySelector('video').readyState>=2)
      await click('.afp-play')
      await decoded()
      console.log('Dub switch held position, pause and sidecar with offset. Original version restored.')
    }
    const before=await page.evaluate(()=>localStorage.getItem('measuredSeasonQuality.v1'))
    await click('.afp-next')
    await page.waitForFunction(()=>document.querySelector('.afp-episodes button:nth-child(2)')?.classList.contains('on'))
    await decoded()
    assert.equal(await page.evaluate(()=>localStorage.getItem('measuredSeasonQuality.v1')),before)
    console.log('Season measurement reuse OK')
    await click('.afp-back')
    await click('.nav[data-v=index]')
    await page.waitForSelector('.card')
    await click('[data-v="sort=4"]')
    await page.waitForSelector('.card')
    await shot('catalog')
    await click('.nav[data-v=week]')
    await page.waitForSelector('.week')
    const future=await page.locator('.week button').count()
    assert.ok(future>=1)
    if(await page.locator('.airing-next time').count()){
      const start=await page.locator('.airing-next time').innerText()
      await page.waitForFunction(prev=>document.querySelector('.airing-next time')?.innerText!==prev,start)
      console.log('Local countdown advanced from',start)
    }
    await shot('week')
    await click('.airing-switch button:first-child')
    const past=await page.locator('.week button').count()
    assert.ok(past>=1)
    console.log('Calendar dates',past,'previous,',future,'upcoming')
    await click('.airing-switch button:last-child')
    assert.equal(await page.locator('.week button').count(),future)
    await page.fill('#term','葬送的芙莉莲')
    await page.press('#term','Enter')
    await page.waitForSelector('.card')
    console.log('Search results',await page.locator('.card b').allTextContents())
    await shot('search')
  }
  if(process.env.QA_HLS){
    // A locally generated, multi-rendition test playlist. No real host is contacted.
    await page.route('https://fixture.invalid/**', async route=>{
      const filename=path.basename(new URL(route.request().url()).pathname)
      if(!/^(?:master\.m3u8|v(?:180|360)(?:\.m3u8|-\d+\.ts))$/.test(filename))return route.abort()
      await route.fulfill({path:path.join(process.env.QA_HLS,filename),
        contentType:filename.endsWith('ts')?'video/mp2t':'application/vnd.apple.mpegurl',
        headers:{'access-control-allow-origin':'*'}})
    })
    await page.fill('#term','https://fixture.invalid/master.m3u8')
    await page.press('#term','Enter')
    await decoded()
    const menu=page.locator('.afp-quality select')
    assert.equal(await menu.locator('option[value^="hls:"]').count(),2)
    await menu.selectOption('hls:180')
    await page.waitForFunction(()=>document.querySelector('video').videoHeight===180)
    await menu.selectOption('auto')
    await page.waitForFunction(()=>document.querySelector('video').videoHeight===360)
    console.log('HLS playback changed from 360P to 180P and back to automatic 360P')
    await click('.afp-back')
  }
  await app.close()
  await launch(clip?[clip]:[])
  if(clip){
    await decoded()
    await page.locator('video').evaluate(v=>{if(v.duration>15)v.currentTime=12})
    await click('.afp-full')
    await page.waitForFunction(()=>!!document.fullscreenElement)
    await page.keyboard.press('Escape')
    await page.waitForFunction(()=>!document.fullscreenElement)
    await click('.afp-play')
    await page.waitForFunction(()=>document.querySelector('video').paused)
    const bounds=()=>app.evaluate(({BrowserWindow})=>BrowserWindow.getAllWindows()[0].getBounds())
    const frame=await bounds()
    const drag=async (selector,from,to)=>{
      const b=await page.locator(selector).boundingBox()
      await page.mouse.move(b.x+from*b.width,b.y+b.height/2)
      await page.mouse.down()
      await page.mouse.move(b.x+to*b.width,b.y+b.height/2,{steps:7})
      await page.mouse.up()
      assert.deepEqual(await bounds(),frame)
    }
    await drag('.afp-seek',.2,.75)
    await page.waitForFunction(()=>{
      const v=document.querySelector('video')
      return !v.seeking&&Math.abs(v.currentTime/v.duration-.75)<.02
    })
    await drag('.afp-volume',.5,.35)
    assert.ok(await page.locator('video').evaluate(v=>Math.abs(v.volume-.35)<.06))
    await click('.afp-tracks')
    await page.locator('.tracks-file').setInputFiles({name:'测试.srt',mimeType:'text/plain',buffer:Buffer.from('1\n00:00:00,000 --> 02:00:00,000\n字幕测试\n')})
    await page.waitForFunction(()=>document.querySelector('.tracks-overlay').textContent==='字幕测试')
    await click('.tracks-delay [data-step="0.5"]')
    await drag('.tracks-size',.2,.6)
    assert.equal(await page.locator('.tracks-delay output').innerText(),'+0.5s')
    assert.equal(await page.locator('.tracks-subs').inputValue(),'ext:0')
    await shot('local')
    await click('.tracks-close')
    console.log('Window stayed fixed during seek, volume and subtitle size drags. Imported SRT and adjusted timing.')
    await click('.afp-back')
    await click('.nav[data-v=history]')
    await page.waitForSelector('.card')
    await click('.card')
    await decoded()
    assert.ok(await page.locator('video').evaluate(v=>v.duration<15||v.currentTime>=11))
    await click('.afp-back')
    const second=path.join(profile,'副本 02.mp4')
    fs.copyFileSync(clip,second)
    await app.close()
    await launch([clip,second])
    await decoded()
    assert.equal(await page.locator('.afp-episodes button').count(),2)
    await click('.afp-next')
    await page.waitForFunction(()=>document.querySelector('.afp-label')?.innerText.startsWith('P2'))
    await decoded()
    await click('.afp-back')
    console.log('Local playback, fullscreen, resume and playlist OK')
  }
  await click('.nav[data-v=ratings]')
  assert.match(await page.locator('.card').innerText(),/测试记录/)
  console.log('Saved data survived restart')
  assert.deepEqual(problems,[])
} catch(err){
  if(page&&!page.isClosed()){
    await shot('failure')
    console.error((await page.locator('body').innerText({timeout:2000})).slice(0,500))
  }
  throw err
} finally{
  await app?.close().catch(()=>{})
  console.log('Test profile:',profile)
}
