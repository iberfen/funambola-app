import webpush from 'npm:web-push@3.6.7';

// Only the database dispatcher can invoke delivery. Private credentials never enter the client bundle.
const project = Deno.env.get('SUPABASE_URL')!;
const serviceKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!;
async function db(path: string, method='GET', body?: unknown) {
 const response=await fetch(project+'/rest/v1/'+path,{method,headers:{apikey:serviceKey,Authorization:'Bearer '+serviceKey,'Content-Type':'application/json',Prefer:'return=representation'},body:body===undefined?undefined:JSON.stringify(body)});
 if(!response.ok)throw new Error('Database operation failed: '+response.status);
 return response.status===204?null:await response.json();
}
export function allowedEndpoint(value: string) {
 try { const u=new URL(value);return u.protocol==='https:'&&!u.username&&!u.password&&(!u.port||u.port==='443')&&(u.hostname==='fcm.googleapis.com'||u.hostname==='updates.push.services.mozilla.com'||u.hostname==='web.push.apple.com'||u.hostname.endsWith('.push.apple.com')||u.hostname.endsWith('.notify.windows.com')); }catch{return false}
}
Deno.serve(async(req: Request)=>{
 if(req.method!=='POST')return new Response('Method not allowed',{status:405});
 const auth=req.headers.get('Authorization');if(!auth?.startsWith('Bearer '))return new Response('Unauthorized',{status:401});
 try {
  const cfg=await db('rpc/push_dispatch_config','POST',{});
  if(!cfg||auth!=='Bearer '+cfg.hookToken)return new Response('Unauthorized',{status:401});
  webpush.setVapidDetails('mailto:funambolasociacion@gmail.com',cfg.publicKey,cfg.privateKey);
  const notifications=await db('rpc/claim_push_notifications','POST',{});
  let delivered=0,failed=0,skipped=0;
  // Bounded concurrency, per-notification leases, and push tags prevent duplicate visible notices.
  for(let offset=0;offset<notifications.length;offset+=10)await Promise.all(notifications.slice(offset,offset+10).map(async(n:any)=>{
   try{
    const profiles=await db('profiles?select=id,is_admin,access_status&id=eq.'+n.recipient_id);
    const profile=profiles?.[0];
    const subs=await db('push_subscriptions?select=endpoint,subscription&user_id=eq.'+n.recipient_id);
    let retry=false;
    if(profile?.access_status==='active'&&(n.category!=='admin'||profile.is_admin)){
     for(const sub of subs){
      if(!allowedEndpoint(sub.endpoint)){await db('push_subscriptions?endpoint=eq.'+encodeURIComponent(sub.endpoint),'DELETE');continue}
      try{await webpush.sendNotification(sub.subscription,JSON.stringify({id:n.id,userId:n.recipient_id,title:n.title,body:n.body,target:n.target}),{TTL:86400,urgency:'normal',timeout:8000});delivered++}
      catch(e:any){if(e.statusCode===404||e.statusCode===410){await db('push_subscriptions?endpoint=eq.'+encodeURIComponent(sub.endpoint),'DELETE')}else{retry=true;failed++}}
     }
    }else skipped++;
    await db('push_notifications?id=eq.'+n.id,'PATCH',retry?{claim_until:new Date(Date.now()+60000).toISOString()}:{sent_at:new Date().toISOString(),claim_until:null});
   }catch{failed++}
  }));
  return Response.json({processed:notifications.length,delivered,failed,skipped});
 }catch{return new Response('Delivery service unavailable',{status:503})}
});
