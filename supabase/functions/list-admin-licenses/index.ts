const headers={'Cache-Control':'no-store','Access-Control-Allow-Origin':'https://3105.pages.dev','Access-Control-Allow-Headers':'authorization, apikey, content-type, x-client-info','Access-Control-Allow-Methods':'POST, OPTIONS'};
const reply=(status:number,data:unknown)=>Response.json(data,{status,headers});
async function currentAdminRole(url: string, anon: string, authorization: string): Promise<"admin" | "superadmin" | null> {
  const response = await fetch(url + "/rest/v1/rpc/current_admin_role", {
    method: "POST",
    headers: { apikey: anon, authorization, "Content-Type": "application/json" },
    body: "{}",
  });
  if (!response.ok) return null;
  const role = await response.json().catch(() => null);
  return role === "admin" || role === "superadmin" ? role : null;
}

Deno.serve(async req=>{
  if(req.method==='OPTIONS') return new Response(null,{status:204,headers});
  if(req.method!=='POST') return reply(405,{error:'method_not_allowed'});
  const authorization=req.headers.get('authorization');
  if(!authorization || !/^Bearer\s+\S+$/i.test(authorization)) return reply(401,{error:'unauthorized'});
  const url=Deno.env.get('SUPABASE_URL');
  const anon=Deno.env.get('SUPABASE_ANON_KEY');
  const service=Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');
  if(!url||!anon||!service) return reply(503,{error:'unavailable'});
  try{
    const auth=await fetch(url+'/auth/v1/user',{headers:{apikey:anon,authorization}});
    if(!auth.ok) return reply(401,{error:'unauthorized'});
    const user = await auth.json();
    if (!(await currentAdminRole(url, anon, authorization))) return reply(403,{error:"forbidden"});
    const input=await req.json();
    const eventId=input?.license_id;
    if(eventId!=null&&(typeof eventId!=='string'||!/^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i.test(eventId))) return reply(400,{error:'invalid_id'});
    const offset=input?.offset??0;
    if(!Number.isSafeInteger(offset)||offset<0) return reply(400,{error:'invalid_offset'});
    const query=new URLSearchParams(eventId
      ?{select:'id,action,device_id,created_at',license_id:'eq.'+eventId}
      :{select:'id,duration_days,status,device_id,activated_at,expires_at,created_at',deleted_at:'is.null'});
    query.set('order','created_at.desc,id.desc');
    query.set('limit','51');
    query.set('offset',String(offset));
    const result=await fetch(url+'/rest/v1/'+(eventId?'license_events':'licenses')+'?'+query,{headers:{apikey:service,authorization:'Bearer '+service}});
    if(!result.ok) return reply(503,{error:'unavailable'});
    const rows=await result.json();
    const now=Date.now();
    if(!eventId) for(const row of rows) if(row.status!=='blocked'&&row.expires_at&&Date.parse(row.expires_at)<=now) row.status='expired';
    return reply(200,{rows:rows.slice(0,50),has_more:rows.length>50});
  }catch{return reply(503,{error:'unavailable'});}
});