-- المعلن يختار دولته، فيظهر إعلانه فيها وتُحسب المساحات لكل سوق وحدها (أوروبا سوق واحدة).
-- ولا يختار التاريخ: يبدأ الشهر فور تأكيد الدفع
create or replace function game.mk(c text) returns text language sql immutable set search_path='' as $$
  select case when c=any('{AD,AL,AT,AX,BA,BE,BG,BY,CH,CY,CZ,DE,DK,EE,ES,FI,FO,FR,GB,GG,GI,GR,HR,HU,IE,IM,IS,IT,JE,LI,LT,LU,LV,MC,MD,ME,MK,MT,NL,NO,PL,PT,RO,RS,SE,SI,SJ,SK,SM,UA,VA,XK}'::text[]) then 'EU' else c end $$;
create or replace function game.ad_used(x text,skip uuid,m text) returns int language sql stable set search_path='' as $$
  select count(*)::int from game.ad_orders o where o.space=x and o.id is distinct from skip and (o.co is null or game.mk(o.co)=m)
    and ((o.st='live' and o.ends>now()) or (o.st='approved' and o.inv_at>now()-interval '1 hour')) $$;
create or replace function game.ad_view(o game.ad_orders) returns jsonb language sql stable set search_path='' as $$
  select jsonb_build_object('id',o.id,'st',case when o.st='live' and o.ends<=now() then 'ended' else o.st end,'why',o.why,'space',o.space,'shop',o.shop,'price',o.price,'co',o.co,
    'from',coalesce(o.starts,game.ad_from(o)),'ends',coalesce(o.ends,game.ad_from(o)+interval '1 month'),'inv',o.inv,'url',o.inv_url,'inv_at',o.inv_at) $$;
drop function if exists public.g_adinfo();
create or replace function public.g_adinfo(co text default null) returns jsonb language sql stable security definer set search_path='' as $$
  select jsonb_build_object('open',(select open from game.ad_conf),'here',game.here(null),
    'spaces',(select jsonb_object_agg(p.space,jsonb_build_object('price',p.price,'full',game.ad_used(p.space,null,game.mk(coalesce(g_adinfo.co,game.here(null),'')))>=p.cap)) from game.ad_spaces p)) $$;
create or replace function public.a_new(o jsonb,ip text) returns jsonb language plpgsql security definer set search_path='' as $$
declare r game.ad_orders; t text:=replace(gen_random_uuid()::text||gen_random_uuid()::text,'-',''); p game.ad_spaces; c text:=o->>'co';
begin
  if not (select open from game.ad_conf) then return '{"err":"closed"}'; end if;
  if c is null or c!~'^[A-Z]{2}$' then return '{"err":"bad"}'; end if;
  perform pg_advisory_xact_lock(771);
  delete from game.ad_orders x where x.st in('check','failed','rejected') and x.made<now()-interval '30 days';
  if (select count(*) from game.ad_orders x where x.ip=a_new.ip and x.made>now()-interval '1 day')>=6
    or (select count(*) from game.ad_orders x where x.made>now()-interval '1 day')>=150 then return '{"err":"slow"}'; end if;
  select * into p from game.ad_spaces z where z.space=o->>'space'; if not found then return '{"err":"bad"}'; end if;
  if game.ad_used(p.space,null,game.mk(c))>=p.cap then return '{"err":"full"}'; end if;
  insert into game.ad_orders(tok,ip,space,shop,body,link,email,price,co) values(encode(sha256(t::bytea),'hex'),a_new.ip,p.space,o->>'shop',o->>'text',o->>'link',o->>'email',p.price,c) returning * into r;
  return jsonb_build_object('id',r.id,'tok',t);
end $$;
create or replace function public.a_hold(i uuid,t text) returns jsonb language plpgsql security definer set search_path='' as $$
declare r game.ad_orders;
begin
  perform pg_advisory_xact_lock(771);
  select * into r from game.ad_orders o where o.id=i and o.tok=encode(sha256(t::bytea),'hex') for update;
  if not found or r.st<>'approved' then return '{"err":"bad"}'; end if;
  if r.made<now()-interval '7 days' then return '{"err":"old"}'; end if;
  if game.ad_used(r.space,r.id,game.mk(r.co))>=(select cap from game.ad_spaces p where p.space=r.space) then return '{"err":"full"}'; end if;
  return game.ad_view(r);
end $$;
drop function if exists game.ad_used(text,uuid);
revoke execute on function game.ad_used(text,uuid,text),game.mk(text) from public;
revoke execute on function public.g_adinfo(text) from public;
grant execute on function public.g_adinfo(text) to anon;
