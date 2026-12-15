const headers={'Cache-Control':'no-store','Access-Control-Allow-Origin':'https://3105.pages.dev','Access-Control-Allow-Headers':'authorization, apikey, content-type, x-client-info','Access-Control-Allow-Methods':'POST, OPTIONS'};
const reply=(status:number,body:unknown)=>Response.json(body,{status,headers});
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

Deno.serve(async request=>{
  if(request.method==='OPTIONS') return new Response(null,{status:204,headers});
  if(request.method!=='POST') return reply(405,{error:'method_not_allowed'});
  const authorization=request.headers.get('authorization')??'';
  if(!/^Bearer \S+$/i.test(authorization)) return reply(401,{error:'unauthorized'});
  const url=Deno.env.get('SUPABASE_URL');
  const anon=Deno.env.get('SUPABASE_ANON_KEY');
  const service=Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');
  if(!url||!anon||!service) return reply(503,{error:'unavailable'});
  try{
    const auth=await fetch(url+'/auth/v1/user',{headers:{apikey:anon,authorization}});
    if(auth.status===401||auth.status===403) return reply(401,{error:'unauthorized'});
    if(!auth.ok) return reply(503,{error:'unavailable'});
    const user = await auth.json();
    if (!(await currentAdminRole(url, anon, authorization))) return reply(403,{error:"forbidden"});
    const body=await request.json().catch(()=>null);
    const action=body?.action;
    const id=body?.license_id;
    const bulk=action==='pause_all'||action==='resume_all';
    if((!bulk&&!['block','unblock','release_device','delete'].includes(action))||(!bulk&&(typeof id!=='string'||!/^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/i.test(id)))){
      return reply(400,{error:'invalid_request'});
    }
    if(bulk){
      const rpc=action==='pause_all'?'block_all_admin_licenses':'resume_all_admin_licenses';
      const result=await fetch(url+'/rest/v1/rpc/'+rpc,{
        method:'POST',headers:{apikey:service,authorization:'Bearer '+service,'Content-Type':'application/json'},
        body:JSON.stringify({p_admin:user.id}),
      });
      if(!result.ok)return reply(503,{error:'unavailable'});
      return reply(200,await result.json());
    }
    const deleting=action==='delete';
    const result=await fetch(url+'/rest/v1/rpc/'+(deleting?'delete_admin_license':'manage_license'),{
      method:'POST',
      headers:{apikey:service,authorization:'Bearer '+service,'Content-Type':'application/json'},
      body:JSON.stringify(deleting
        ?{p_license_id:id,p_admin:user.id}
        :{p_license_id:id,p_action:action,p_admin:user.id}),
    });
    if(!result.ok) return reply(503,{error:'unavailable'});
    const state=await result.json();
    const code=state.error==='not_found'?404:state.error==='already_deleted'?409:state.error?400:200;
    return reply(code,state);
  }catch{return reply(503,{error:'unavailable'});}
});