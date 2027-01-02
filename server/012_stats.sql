-- لوحة المالك: أرقام مجمّعة عن اللعبة، لا تظهر إلا لجهاز المالك
-- لكل جهاز: آخر ظهور، ورمز الدولة من الشبكة، والمنصة، واللغة، وفئة عامة اختيارية (m رجل، w امرأة، c أقل من 18). لا يُحفظ عنوان الإنترنت ولا تاريخ الميلاد
alter table game.devices add column if not exists seen timestamptz,add column if not exists co text,add column if not exists pf text,add column if not exists lang text,add column if not exists seg text check(seg in('m','w','c'));
create index if not exists devices_seen on game.devices(seen desc);
create table if not exists game.visits(day date not null,dev text not null references game.devices(id) on delete cascade,co text,st int not null default 0,ps int not null default 0,tr int not null default 0,sec int not null default 0,primary key(day,dev));
create table if not exists game.pulse(h timestamptz not null,dev text not null references game.devices(id) on delete cascade,primary key(h,dev));
create table if not exists game.owners(dev text primary key references game.devices(id) on delete cascade,at timestamptz not null default now());
create table if not exists game.pairs(code text primary key,dev text not null unique references game.devices(id) on delete cascade,at timestamptz not null default now());
alter table game.visits enable row level security;alter table game.pulse enable row level security;alter table game.owners enable row level security;alter table game.pairs enable row level security;
create or replace function game.today() returns date language sql stable set search_path='' as $$ select (now() at time zone 'Asia/Riyadh')::date $$;
-- نبضة كل دقيقتين ما دامت اللعبة مفتوحة أمام اللاعب
create or replace function public.g_ping(d text,s text,j jsonb) returns jsonb language plpgsql security definer set search_path='' as $$
declare o timestamptz; c text:=game.here(null); f jsonb:=coalesce(j,'{}'); n int[]; el int;
begin
  perform game.auth(d,s);
  select seen into o from game.devices where id=d;
  el:=least(300,coalesce(extract(epoch from now()-o),120)+5)::int;
  select array_agg(greatest(0,least(case when f->>k~'^\d{1,6}$' then (f->>k)::int else 0 end,m))) into n from unnest(array['st','ps','tr','sec'],array[200,200,200,el]) x(k,m);
  update game.devices set seen=now(),co=coalesce(c,co),pf=case when f->>'pf' in('web','android','ios') then f->>'pf' else coalesce(pf,'web') end,
    lang=case when f->>'lang'~'^[a-z]{2}$' then f->>'lang' else lang end,seg=case when f->>'seg' in('m','w','c') then f->>'seg' end where id=d;
  insert into game.visits as v(day,dev,co,st,ps,tr,sec) values(game.today(),d,c,n[1],least(n[2],n[1]),n[3],n[4])
    on conflict(day,dev) do update set co=coalesce(excluded.co,v.co),st=v.st+excluded.st,ps=v.ps+excluded.ps,tr=v.tr+excluded.tr,sec=v.sec+excluded.sec;
  insert into game.pulse values(date_trunc('hour',now()),d) on conflict do nothing;
  if random()<.01 then delete from game.pulse where h<now()-interval '8 days'; delete from game.visits where day<game.today()-400; delete from game.pairs where at<now()-interval '1 day'; end if;
  return jsonb_build_object('own',exists(select 1 from game.owners w where w.dev=d));
end $$;
-- رمز ربط مؤقت يظهر على جهاز المالك، ثم يُعتمد من لوحة قاعدة البيانات فقط
create or replace function public.g_pair(d text,s text) returns text language plpgsql security definer set search_path='' as $$
declare k text;
begin
  perform game.auth(d,s);
  if exists(select 1 from game.owners w where w.dev=d) then return 'own'; end if;
  select string_agg(substr('ABCDEFGHJKMNPQRSTUVWXYZ23456789',1+(get_byte(b,i)%31),1),'') into k from (select decode(replace(gen_random_uuid()::text,'-',''),'hex') b) q,generate_series(0,5) i;
  delete from game.pairs where dev=d; insert into game.pairs(code,dev) values(k,d); return k;
end $$;
create or replace function public.g_stats(d text,s text) returns jsonb language plpgsql security definer set search_path='' as $$
declare t date:=game.today(); r jsonb; i game.devices;
begin
  perform game.auth(d,s);
  if not exists(select 1 from game.owners w where w.dev=d) then raise exception 'not owner'; end if;
  with dv as materialized(select id,co,pf,lang,seg,seen,(made at time zone 'Asia/Riyadh')::date md from game.devices where pf is not null),
  v as materialized(select * from game.visits where day>t-38)
  select jsonb_build_object('at',extract(epoch from now())*1000,
    'now',(select count(*) from dv where seen>now()-interval '4 minutes'),
    'dau',(select count(*) from v where day=t),'yes',(select count(*) from v where day=t-1),'wau',(select count(distinct dev) from v where day>t-7),'mau',(select count(distinct dev) from v where day>t-30),
    'inst',(select count(*) from dv),'i1',(select count(*) from dv where md=t),'i7',(select count(*) from dv where md>t-7),'i30',(select count(*) from dv where md>t-30),
    'pf',(select coalesce(jsonb_object_agg(pf,n),'{}') from(select pf,count(*) n from dv group by 1) q),
    'names',(select count(*) from game.names),'ranked',(select count(*) from game.players where p>0),
    'hours',(select jsonb_agg(jsonb_build_array(extract(epoch from h)*1000,(select count(*) from game.pulse p where p.h=g.h)) order by h) from generate_series(date_trunc('hour',now())-interval '23 hours',date_trunc('hour',now()),interval '1 hour') g(h)),
    'days',(select jsonb_agg(jsonb_build_array(g::date,(select count(*) from v where day=g::date),(select count(*) from dv where md=g::date),(select coalesce(sum(st),0) from v where day=g::date)) order by g) from generate_series(t-29,t,interval '1 day') g),
    'st1',(select coalesce(sum(st),0) from v where day=t),'st7',(select coalesce(sum(st),0) from v where day>t-7),'ps7',(select coalesce(sum(ps),0) from v where day>t-7),'tr7',(select coalesce(sum(tr),0) from v where day>t-7),
    'min7',(select round(coalesce(avg(sec),0)/60.0,1) from v where day>t-7),
    'r1',(select jsonb_build_array(count(*) filter(where exists(select 1 from v where v.dev=dv.id and v.day=dv.md+1)),count(*)) from dv where md between t-30 and t-1),
    'r7',(select jsonb_build_array(count(*) filter(where exists(select 1 from v where v.dev=dv.id and v.day>=dv.md+7)),count(*)) from dv where md between t-37 and t-7),
    'ci',(select coalesce(jsonb_agg(jsonb_build_array(co,n) order by n desc,co),'[]') from(select co,count(*) n from dv where co is not null group by 1 order by 2 desc,1 limit 10) q),
    'ca',(select coalesce(jsonb_agg(jsonb_build_array(co,n,u) order by n desc,u desc,co),'[]') from(select co,sum(st) n,count(distinct dev) u from v where co is not null and day>t-30 group by 1 having sum(st)>0 order by 2 desc,3 desc,1 limit 10) q),
    'seg',(select jsonb_build_object('m',count(*) filter(where seg='m'),'w',count(*) filter(where seg='w'),'c',count(*) filter(where seg='c'),'x',count(*) filter(where seg is null)) from dv),
    'sa',(select jsonb_build_object('m',coalesce(sum(st) filter(where seg='m'),0),'w',coalesce(sum(st) filter(where seg='w'),0),'c',coalesce(sum(st) filter(where seg='c'),0),'x',coalesce(sum(st) filter(where seg is null),0)) from v join dv on dv.id=v.dev where day>t-30),
    'lang',(select coalesce(jsonb_agg(jsonb_build_array(lang,n) order by n desc,lang),'[]') from(select lang,count(*) n from dv where lang is not null group by 1 order by 2 desc,1 limit 12) q),
    'tiers',(select jsonb_build_array(count(*) filter(where l<=10),count(*) filter(where l between 11 and 20),count(*) filter(where l>20)) from game.players where p>0),
    'ads',(select jsonb_build_object('live',count(*) filter(where st='live' and ends>now()),'sum',coalesce(sum(price) filter(where starts is not null),0),'m',coalesce(sum(price) filter(where starts>now()-interval '30 days'),0)) from game.ad_orders)
  ) into r;
  return r;
end $$;
revoke execute on function game.today() from public;
revoke execute on function public.g_ping(text,text,jsonb),public.g_pair(text,text),public.g_stats(text,text) from public;
grant execute on function public.g_ping(text,text,jsonb),public.g_pair(text,text),public.g_stats(text,text) to anon;
