// Niset në dosjen ku skica.py i la HTML-të.
const {chromium}=require('playwright');(async()=>{const b=await chromium.launch();const p=await b.newPage({viewport:{width:1240,height:300},deviceScaleFactor:2});for(const n of ['sistemi','shitja']){await p.goto('file://'+process.cwd()+'/'+n+'.html');await p.waitForTimeout(200);await p.screenshot({path:n+'.png',fullPage:true});}await b.close()})()
