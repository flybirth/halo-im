export const CAMERA_VIDEO_SECONDS=60
export function cameraError(error){return ({NotAllowedError:'未允许摄像头或麦克风，请在浏览器设置中开启权限',NotFoundError:'没有找到可用的摄像头或麦克风',NotReadableError:'设备正在被其他程序使用，请关闭占用后重试'})[error?.name]||'拍摄未完成，请重试或选择本地视频'}
export function compatibleVideoMime(Recorder=globalThis.MediaRecorder){return ['video/mp4;codecs=avc1.42E01E,mp4a.40.2','video/mp4'].find(type=>Recorder?.isTypeSupported?.(type))||''}
export function inspectDesktopVideo(file,environment={}) {
  const doc=environment.document||globalThis.document,URLs=environment.URL||globalThis.URL
  if(!file||!/^video\//.test(file.type)||file.size<=0||file.size>90*1024*1024)return Promise.reject(Error('请选择 90 MB 以内的视频文件'))
  return new Promise((resolve,reject)=>{
    const video=doc.createElement('video'),url=URLs.createObjectURL(file);let done=false,timer
    function finish(error,value){if(done)return;done=true;clearTimeout(timer);environment.signal?.removeEventListener('abort',aborted);video.onloadeddata=video.onerror=null;video.pause();video.removeAttribute('src');video.load();URLs.revokeObjectURL(url);error?reject(error):resolve(value)}
    function aborted(){finish(Error('视频读取已取消'))}
    environment.signal?.addEventListener('abort',aborted,{once:true})
    if(environment.signal?.aborted){aborted();return}
    timer=setTimeout(()=>finish(Error('视频读取超时，请选择其他视频')),15000)
    video.muted=true;video.preload='auto';video.playsInline=true
    video.onerror=()=>finish(Error('浏览器无法读取这个视频，请选择 MP4 视频'))
    video.onloadeddata=async()=>{try{if(!Number.isFinite(video.duration)||video.duration<=0||!video.videoWidth||!video.videoHeight)throw Error('视频时长或画面无效');const canvas=doc.createElement('canvas');const scale=Math.min(1,640/video.videoWidth);canvas.width=Math.max(1,Math.round(video.videoWidth*scale));canvas.height=Math.max(1,Math.round(video.videoHeight*scale));canvas.getContext('2d').drawImage(video,0,0,canvas.width,canvas.height);const blob=await new Promise(resolve=>canvas.toBlob(resolve,'image/jpeg',.85));if(!blob)throw Error('无法生成视频封面');finish(null,{duration:Math.max(1,Math.round(video.duration)),width:canvas.width,height:canvas.height,snapshotFile:new File([blob],'video-cover.jpg',{type:'image/jpeg'})})}catch(e){finish(e)}}
    video.src=url;video.load()
  })
}
