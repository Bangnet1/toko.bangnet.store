import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { validateFulfillmentInput } from "./request_validation.ts";
const cors={"Access-Control-Allow-Origin":"*","Access-Control-Allow-Headers":"authorization, x-client-info, apikey, content-type","Access-Control-Allow-Methods":"POST, OPTIONS"};
const reply=(data:unknown,status=200)=>new Response(JSON.stringify(data),{status,headers:{...cors,"Content-Type":"application/json"}});
Deno.serve(async(req:Request)=>{
 if(req.method==="OPTIONS")return new Response("ok",{headers:cors});
 if(req.method!=="POST")return reply({error:"Method not allowed."},405);
 try{
  const url=Deno.env.get("SUPABASE_URL"),serviceKey=Deno.env.get("SUPABASE_SERVICE_ROLE_KEY"),anonKey=Deno.env.get("SUPABASE_ANON_KEY"),authorization=req.headers.get("authorization")||"";
  if(!url||!serviceKey||!anonKey||!authorization.toLowerCase().startsWith("bearer "))return reply({error:"Login administrator diperlukan."},401);
  const auth=createClient(url,anonKey,{auth:{persistSession:false}}),token=authorization.slice(7).trim();
  const {data:authData,error:authError}=await auth.auth.getUser(token);
  if(authError||!authData.user||authData.user.email?.toLowerCase()!=="bangunwicaksono553@gmail.com")return reply({error:"Akses hanya untuk administrator toko."},403);
  const MAX_BODY_BYTES=16*1024;
  const declaredLength=Number(req.headers.get("content-length")||"0");
  if(declaredLength>MAX_BODY_BYTES)return reply({error:"Ukuran permintaan terlalu besar."},413);
  if(!req.body)return reply({error:"Body permintaan wajib diisi."},400);
  const reader=req.body.getReader(),chunks:Uint8Array[]=[];
  let totalBytes=0;
  try{
   while(true){
    const {done,value}=await reader.read();
    if(done)break;
    totalBytes+=value.byteLength;
    if(totalBytes>MAX_BODY_BYTES){
     await reader.cancel();
     return reply({error:"Ukuran permintaan terlalu besar."},413);
    }
    chunks.push(value);
   }
  }finally{reader.releaseLock();}
  const rawBody=new Uint8Array(totalBytes);
  let offset=0;
  for(const chunk of chunks){rawBody.set(chunk,offset);offset+=chunk.byteLength;}
  let body:Record<string,unknown>;
  try{
   const parsed:unknown=JSON.parse(new TextDecoder().decode(rawBody));
   if(!parsed||typeof parsed!=="object"||Array.isArray(parsed))return reply({error:"Format body permintaan tidak valid."},400);
   body=parsed as Record<string,unknown>;
  }catch{return reply({error:"JSON permintaan tidak valid."},400);}
  const validated=validateFulfillmentInput(body);
  if(!validated)return reply({error:"Data pengiriman tidak valid atau melebihi batas."},400);
  const {orderId,itemIndex,deliveryType,deliveryData,notes}=validated;
  const db=createClient(url,serviceKey,{auth:{persistSession:false}});
  const {data:order,error}=await db.from("store_orders").select("id,status,items,fulfillment_status").eq("id",orderId).maybeSingle();
  if(error||!order)return reply({error:"Pesanan tidak ditemukan."},404);
  if(order.status!=="paid")return reply({error:"Pengiriman hanya bisa dilakukan untuk pesanan yang sudah dibayar."},409);
  const items=Array.isArray(order.items)?order.items:[],item=items[itemIndex];
  if(!item)return reply({error:"Item pesanan tidak ditemukan."},404);

  // Use the variant snapshot saved at checkout. For older orders that lack variant_id,
  // recover it only when exactly one variant matches the purchased unit price.
  let variantId=String(item.variant_id||"");
  let variantName=String(item.variant_name||"");
  let duration=Math.max(0,Number(item.duration_days||0));
  let productDuration=0;
  if(item.product_id){
   const {data:product}=await db.from("products").select("duration_days,variants").eq("id",item.product_id).maybeSingle();
   if(product){
    productDuration=Math.max(0,Number(product.duration_days||0));
    const variants=Array.isArray(product.variants)?product.variants:[];
    if(variants.length){
     let matched=variantId?variants.filter((v:any)=>String(v.id)===variantId):[];
     if(!matched.length&&Number(item.unit_price)>0){
      matched=variants.filter((v:any)=>Number(v.price)===Number(item.unit_price)&&(!variantName||String(v.name)===variantName));
     }
     if(matched.length===1){
      variantId=String(matched[0].id||"");
      variantName=String(matched[0].name||variantName);
      duration=Math.max(0,Number(matched[0].duration_days||0));
     }else if(!variantId&&variants.length>0){
      return reply({error:"Varian pesanan lama tidak dapat dikenali secara unik. Periksa harga dan varian pesanan sebelum mengirim."},409);
     }
    }else if(duration===0){
     duration=productDuration;
    }
   }
  }
  if(duration===0&&variantId){
   // A selected variant with zero days intentionally represents an unlimited package.
   duration=0;
  }
  const itemPatch:Record<string,unknown>={duration_days:duration};
  if(variantId)itemPatch.variant_id=variantId;
  if(variantName)itemPatch.variant_name=variantName;
  const {data:result,error:saveError}=await db.rpc("store_admin_save_fulfillment_atomic",{
   p_order_id:order.id,
   p_item_index:itemIndex,
   p_item_patch:itemPatch,
   p_product_id:item.product_id||null,
   p_product_name:String(item.name||"Produk"),
   p_quantity:Number(item.quantity||1),
   p_duration_days:duration,
   p_delivery_type:deliveryType,
   p_delivery_data:deliveryData,
   p_notes:notes||null,
   p_created_by:authData.user.id,
   p_resend:validated.resend
  });
  if(saveError){
   console.error("atomic fulfillment save failed",saveError);
   if(saveError.code==="P0002")return reply({error:"Pesanan tidak ditemukan."},404);
   if(saveError.code==="22023")return reply({error:"Pesanan atau data pengiriman tidak valid."},409);
   return reply({error:"Gagal menyimpan data pengiriman."},500);
  }
  return reply(result||{success:true});
 }catch(error){console.error("admin fulfillment error",error);return reply({error:"Permintaan pengiriman gagal diproses."},500);}
});
