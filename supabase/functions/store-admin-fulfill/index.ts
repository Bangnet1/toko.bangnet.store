import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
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
  const orderId=typeof body.order_id==="string"?body.order_id.trim():"";
  const itemIndex=body.item_index;
  const deliveryType=body.delivery_type===undefined?"voucher_code":body.delivery_type;
  const deliveryData=typeof body.delivery_data==="string"?body.delivery_data.trim():"";
  const notes=body.notes===undefined?"":typeof body.notes==="string"?body.notes.trim():null;
  if(!/^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(orderId)||
     typeof itemIndex!=="number"||!Number.isSafeInteger(itemIndex)||itemIndex<0||
     typeof deliveryType!=="string"||!["voucher_code","serial_number","account","manual"].includes(deliveryType)||
     !deliveryData||deliveryData.length>10000||notes===null||notes.length>1000||
     (body.resend!==undefined&&typeof body.resend!=="boolean")){
   return reply({error:"Data pengiriman tidak valid atau melebihi batas."},400);
  }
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
  const {data:previousFulfillment,error:previousError}=await db.from("store_fulfillments").select("start_at,expires_at,delivered_at").eq("order_id",order.id).eq("item_index",itemIndex).maybeSingle();
  if(previousError)return reply({error:"Data pengiriman sebelumnya gagal dimuat."},500);
  const isResend=body.resend===true&&!!previousFulfillment;
  const start=isResend&&previousFulfillment.start_at?new Date(previousFulfillment.start_at):new Date();
  const expires=isResend?(previousFulfillment.expires_at?new Date(previousFulfillment.expires_at):null):(duration>0?new Date(start.getTime()+duration*86400000):null);
  const deliveredAt=isResend&&previousFulfillment.delivered_at?previousFulfillment.delivered_at:start.toISOString();
  const updatedItems=items.map((entry:any,index:number)=>index===itemIndex?{...entry,...(variantId?{variant_id:variantId}:{}),...(variantName?{variant_name:variantName}:{}),duration_days:duration}:entry);
  const {error:snapshotError}=await db.from("store_orders").update({items:updatedItems,updated_at:start.toISOString()}).eq("id",order.id);
  if(snapshotError){console.error("order variant snapshot update failed",snapshotError);return reply({error:"Gagal menyimpan masa aktif varian pada riwayat pesanan."},500);}
  const {error:saveError}=await db.from("store_fulfillments").upsert({
   order_id:order.id,item_index:itemIndex,product_id:item.product_id||null,product_name:String(item.name||"Produk"),
   quantity:Number(item.quantity||1),duration_days:duration,delivery_type:deliveryType,delivery_data:deliveryData,
   notes:notes||null,start_at:start.toISOString(),expires_at:expires?.toISOString()||null,delivered_at:deliveredAt,
   created_by:authData.user.id,updated_at:start.toISOString()
  },{onConflict:"order_id,item_index"});
  if(saveError){console.error("fulfillment save failed",saveError);return reply({error:"Gagal menyimpan data pengiriman."},500);}
  const {data:fulfillmentRows,error:countError}=await db.from("store_fulfillments").select("item_index").eq("order_id",order.id);
  if(countError)return reply({error:"Data tersimpan, tetapi status pengiriman belum dapat diperbarui."},500);
  const fulfilledIndexes=new Set((fulfillmentRows||[]).map((row:any)=>Number(row.item_index)));
  const delivered=items.length>0&&items.every((_entry:any,index:number)=>fulfilledIndexes.has(index));
  const {error:updateError}=await db.from("store_orders").update({fulfillment_status:delivered?"delivered":"partially_delivered",updated_at:new Date().toISOString()}).eq("id",order.id);
  if(updateError)return reply({error:"Data tersimpan, tetapi status pesanan belum dapat diperbarui."},500);
  return reply({success:true,fulfillment_status:delivered?"delivered":"partially_delivered",duration_days:duration,expires_at:expires?.toISOString()||null});
 }catch(error){console.error("admin fulfillment error",error);return reply({error:"Permintaan pengiriman gagal diproses."},500);}
});
