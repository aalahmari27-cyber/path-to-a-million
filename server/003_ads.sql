-- الإعلانات الذاتية: طلب، ثم فحص آلي، ثم دفع مؤكد من بوابة الدفع، ثم نشر 30 يومًا
create table if not exists game.ad_spaces(space text primary key, price int not null check(price>0), cap int not null check(cap>0));
insert into game.ad_spaces values('home',49,3),('between',79,60),('result',99,20) on conflict do nothing;
create table if not exists game.ad_conf(one boolean primary key default true check(one), open boolean not null default false);
insert into game.ad_conf default values on conflict do nothing;
create table if not exists game.ad_orders(
  id uuid primary key default gen_random_uuid(), tok text not null, ip text not null, made timestamptz not null default now(),
  space text not null references game.ad_spaces(space), shop text not null, body text not null, link text not null, email text not null, img text not null default '',
  st text not null default 'check' check(st in('check','failed','rejected','approved','live','stopped')), why jsonb not null default '{}',
  price int not null, inv text unique, inv_url text, inv_at timestamptz, paid_at timestamptz, starts timestamptz, ends timestamptz);
create index if not exists ad_orders_live on game.ad_orders(space,ends) where st='live';
create index if not exists ad_orders_made on game.ad_orders(made);
alter table game.ad_spaces enable row level security; alter table game.ad_conf enable row level security; alter table game.ad_orders enable row level security;

create or replace function game.ad_used(x text,skip uuid) returns int language sql stable set search_path='' as $$
  select count(*)::int from game.ad_orders o where o.space=x and o.id is distinct from skip and ((o.st='live' and o.ends>now()) or (o.st='approved' and o.inv_at>now()-interval '1 hour')) $$;
create or replace function game.ad_view(o game.ad_orders) returns jsonb language sql stable set search_path='' as $$
  select jsonb_build_object('id',o.id,'st',case when o.st='live' and o.ends<=now() then 'ended' else o.st end,'why',o.why,'space',o.space,'shop',o.shop,'price',o.price,'ends',o.ends,'inv',o.inv,'url',o.inv_url,'inv_at',o.inv_at) $$;

-- عامة: ما يراه اللاعبون والمعلنون
create or replace function public.g_ads(d text default null,s text default null) returns jsonb language sql stable security definer set search_path='' as $$
  select coalesce(jsonb_agg(jsonb_build_object('id',o.id,'shop',o.shop,'text',o.body,'link',o.link,'img',o.img,'place',o.space,'from',to_char(o.starts-interval '1 day','YYYY-MM-DD'),'to',to_char(o.ends,'YYYY-MM-DD')) order by o.id),'[]')
  from game.ad_orders o where o.st='live' and o.ends>now() $$;
create or replace function public.g_adinfo() returns jsonb language sql stable security definer set search_path='' as $$
  select jsonb_build_object('open',(select open from game.ad_conf),'spaces',(select jsonb_object_agg(p.space,jsonb_build_object('price',p.price,'full',game.ad_used(p.space,null)>=p.cap)) from game.ad_spaces p)) $$;

-- خاصة بوظيفة الخادم فقط
create or replace function public.a_new(o jsonb,ip text) returns jsonb language plpgsql security definer set search_path='' as $$
declare r game.ad_orders; t text:=replace(gen_random_uuid()::text||gen_random_uuid()::text,'-',''); p game.ad_spaces;
begin
  if not (select open from game.ad_conf) then return '{"err":"closed"}'; end if;
  perform pg_advisory_xact_lock(771);
  delete from game.ad_orders x where x.st in('check','failed','rejected') and x.made<now()-interval '30 days';
  if (select count(*) from game.ad_orders x where x.ip=a_new.ip and x.made>now()-interval '1 day')>=6
    or (select count(*) from game.ad_orders x where x.made>now()-interval '1 day')>=150 then return '{"err":"slow"}'; end if;
  select * into p from game.ad_spaces z where z.space=o->>'space'; if not found then return '{"err":"bad"}'; end if;
  if game.ad_used(p.space,null)>=p.cap then return '{"err":"full"}'; end if;
  insert into game.ad_orders(tok,ip,space,shop,body,link,email,price) values(encode(sha256(t::bytea),'hex'),a_new.ip,p.space,o->>'shop',o->>'text',o->>'link',o->>'email',p.price) returning * into r;
  return jsonb_build_object('id',r.id,'tok',t);
end $$;
create or replace function public.a_judge(i uuid,ok boolean,w jsonb,pic text) returns void language sql security definer set search_path='' as $$
  update game.ad_orders set st=case when ok is null then 'failed' when ok then 'approved' else 'rejected' end,why=coalesce(w,'{}'),img=coalesce(pic,'') where id=i and st='check' $$;
create or replace function public.a_get(i uuid,t text) returns jsonb language sql stable security definer set search_path='' as $$
  select game.ad_view(o) from game.ad_orders o where o.id=i and o.tok=encode(sha256(t::bytea),'hex') $$;
-- حجز المساحة ساعة أثناء الدفع
create or replace function public.a_hold(i uuid,t text) returns jsonb language plpgsql security definer set search_path='' as $$
declare r game.ad_orders;
begin
  perform pg_advisory_xact_lock(771);
  select * into r from game.ad_orders o where o.id=i and o.tok=encode(sha256(t::bytea),'hex') for update;
  if not found or r.st<>'approved' then return '{"err":"bad"}'; end if;
  if r.made<now()-interval '7 days' then return '{"err":"old"}'; end if;
  if game.ad_used(r.space,r.id)>=(select cap from game.ad_spaces p where p.space=r.space) then return '{"err":"full"}'; end if;
  return game.ad_view(r);
end $$;
create or replace function public.a_inv(i uuid,n text,u text) returns void language sql security definer set search_path='' as $$
  update game.ad_orders set inv=n,inv_url=u,inv_at=now() where id=i and st='approved' $$;
-- النشر لا يتم إلا إذا طابق المبلغ والعملة والفاتورة، ولا تتمدد المدة إذا تكرر الإشعار
create or replace function public.a_paid(i uuid,n text,amt int,cur text) returns boolean language plpgsql security definer set search_path='' as $$
begin
  update game.ad_orders o set st='live',paid_at=now(),starts=now(),ends=now()+interval '30 days' where o.id=i and o.inv=n and o.st='approved' and o.price*100=amt and cur='SAR';
  return exists(select 1 from game.ad_orders o where o.id=i and o.inv=n and o.st='live');
end $$;

revoke execute on function game.ad_used(text,uuid),game.ad_view(game.ad_orders) from public;
do $$ declare f text; begin
  foreach f in array array['a_new(jsonb,text)','a_judge(uuid,boolean,jsonb,text)','a_get(uuid,text)','a_hold(uuid,text)','a_inv(uuid,text,text)','a_paid(uuid,text,int,text)'] loop
    execute 'revoke execute on function public.'||f||' from public,anon,authenticated'; execute 'grant execute on function public.'||f||' to service_role'; end loop;
  foreach f in array array['g_ads(text,text)','g_adinfo()'] loop execute 'revoke execute on function public.'||f||' from public'; execute 'grant execute on function public.'||f||' to anon'; end loop; end $$;

-- مخزن صور الإعلانات: القراءة للجميع، والكتابة لوظيفة الخادم فقط
do $$ begin if to_regclass('storage.buckets') is not null then
  insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types) values('ads','ads',true,1048576,array['image/jpeg']) on conflict(id) do nothing; end if; end $$;
