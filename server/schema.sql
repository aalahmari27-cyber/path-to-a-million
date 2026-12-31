-- خادم «الطريق إلى المليون»: الترتيب العالمي وفرق الأصدقاء.
-- الجداول في مخطط خاص لا يصل إليه التطبيق مباشرة، والدوال العامة أدناه هي المنفذ الوحيد.
create schema if not exists game;
revoke all on schema game from public;

create table if not exists game.devices(id text primary key, secret text not null, made timestamptz not null default now());
create table if not exists game.players(
  dev text not null references game.devices(id) on delete cascade, pid text not null,
  n text not null, p bigint not null default 0, l int not null default 1,
  at timestamptz not null default now(), seen timestamptz not null default now(), hidden boolean not null default false,
  primary key(dev,pid));
create index if not exists players_rank on game.players(p desc,l desc,at) where not hidden;
create table if not exists game.teams(code text primary key, made timestamptz not null default now());
create table if not exists game.members(
  dev text primary key references game.devices(id) on delete cascade,
  code text not null references game.teams(code) on delete cascade, pid text not null, n text not null, joined timestamptz not null default now());
create index if not exists members_code on game.members(code);
create table if not exists game.msgs(
  id bigint generated always as identity primary key, code text not null references game.teams(code) on delete cascade,
  dev text not null references game.devices(id) on delete cascade, x text not null, t timestamptz not null default now(), hidden boolean not null default false);
create index if not exists msgs_code on game.msgs(code,id desc);
create table if not exists game.reports(
  dev text not null references game.devices(id) on delete cascade, kind text not null, ref text not null, body text, t timestamptz not null default now(),
  primary key(dev,kind,ref));
alter table game.devices enable row level security; alter table game.players enable row level security;
alter table game.teams enable row level security; alter table game.members enable row level security;
alter table game.msgs enable row level security; alter table game.reports enable row level security;

-- كل جهاز له رقم معلن ومفتاح سري يُحفظ مشفّرًا
create or replace function game.auth(d text,s text) returns void language plpgsql security definer set search_path='' as $$
declare h text:=encode(sha256(convert_to(s,'UTF8')),'hex'); k text;
begin
  if d is null or s is null or d!~'^[a-f0-9]{16,40}$' or s!~'^[a-f0-9]{32,80}$' then raise exception 'bad device'; end if;
  insert into game.devices(id,secret) values(d,h) on conflict(id) do nothing;
  select secret into k from game.devices where id=d;
  if k<>h then raise exception 'bad device'; end if;
end $$;

create or replace function game.clean(x text,m int) returns text language sql immutable set search_path='' as $$
  select left(btrim(regexp_replace(regexp_replace(coalesce(x,''),'[[:cntrl:]]',' ','g'),'\s+',' ','g')),m) $$;

-- منع الروابط وأرقام الهواتف. النقاط المكتوبة بفواصل مثل 1,000,000 مسموحة
create or replace function game.unsafe(x text) returns boolean language sql immutable set search_path='' as $$
  with a as(select regexp_replace(translate(x,'٠١٢٣٤٥٦٧٨٩۰۱۲۳۴۵۶۷۸۹','01234567890123456789'),'\m\d{1,3}(,\d{3})+\M',' ','g') y)
  select y~*'https?:|www\.|\S@\S|\m[\w-]+\.(com|net|org|io|me|co|sa|app|gg|info|ru|de|fr)\M' or y~'(\d[\s().+-]*){8,}' from a $$;

-- تسجيل النقاط. لا تنقص النقاط، ولا تزيد أسرع مما يمكن لعبه: مليون كل 20 ثانية
create or replace function public.g_submit(d text,s text,ps jsonb,cur text default null) returns jsonb language plpgsql security definer set search_path='' as $$
declare v jsonb; o game.players; nm text; pt bigint; lv int; cap bigint; r jsonb:='{}'; c int:=0;
begin
  perform game.auth(d,s);
  if jsonb_typeof(ps)<>'array' then raise exception 'bad list'; end if;
  for v in select * from jsonb_array_elements(ps) loop
    c:=c+1; exit when c>20;
    nm:=game.clean(v->>'n',16); continue when nm='' or game.unsafe(nm) or coalesce(v->>'i','')!~'^[a-z0-9]{4,24}$';
    pt:=greatest(0,least(coalesce((v->>'p')::numeric,0),1e15))::bigint/1000*1000; lv:=greatest(1,least(coalesce((v->>'l')::numeric,1),100000))::int;
    select * into o from game.players where dev=d and pid=v->>'i' for update;
    if not found then
      continue when (select count(*) from game.players where dev=d)>=20;
      pt:=least(pt,5000000);
      insert into game.players(dev,pid,n,p,l) values(d,v->>'i',nm,pt,least(lv,pt/1000000+1)) on conflict do nothing;
    else
      cap:=floor(least(extract(epoch from now()-o.seen),1e8)*50000)::bigint;
      pt:=greatest(o.p,least(pt,(o.p+cap)/1000*1000));
      update game.players set n=nm,p=pt,l=greatest(o.l,least(lv,pt/1000000+1)),at=case when pt>o.p then now() else o.at end,
        seen=case when pt>o.p then now() else o.seen end where dev=d and pid=v->>'i';
    end if;
    r:=r||jsonb_build_object(v->>'i',pt);
    if v->>'i'=cur then update game.members set pid=cur,n=nm where dev=d; end if;
  end loop;
  return r;
end $$;

-- أعلى 100 لاعب في العالم، ومركز اللاعب الحالي مهما كان
create or replace function public.g_top(d text,s text,pid text default null) returns jsonb language plpgsql security definer set search_path='' as $$
declare m game.players; k bigint; r jsonb;
begin
  perform game.auth(d,s);
  select jsonb_agg(jsonb_build_object('u',q.dev,'id',q.pid,'n',q.n,'p',q.p,'l',q.l,'at',floor(extract(epoch from q.at)*1000)) order by q.p desc,q.l desc,q.at) into r
    from(select * from game.players where not hidden and p>0 order by p desc,l desc,at limit 100) q;
  select * into m from game.players x where x.dev=d and x.pid=g_top.pid;
  if found and m.p>0 then select count(*)+1 into k from game.players x where not x.hidden and (x.p>m.p or x.p=m.p and x.l>m.l or x.p=m.p and x.l=m.l and x.at<m.at); end if;
  return jsonb_build_object('rows',coalesce(r,'[]'),'rank',k,'total',(select count(*) from game.players where not hidden and p>0));
end $$;

create or replace function public.g_team_make(d text,s text,pid text,n text) returns text language plpgsql security definer set search_path='' as $$
declare c text; nm text:=game.clean(n,16); b bytea;
begin
  perform game.auth(d,s); if nm='' or game.unsafe(nm) then raise exception 'bad name'; end if;
  if exists(select 1 from game.members m where m.dev=d and m.joined>now()-interval '5 seconds') then raise exception 'slow down'; end if;
  loop b:=decode(replace(gen_random_uuid()::text,'-',''),'hex');
    select string_agg(substr('ABCDEFGHJKLMNPQRSTUVWXYZ23456789',get_byte(b,i)%32+1,1),'') into c from unnest(array[0,1,2,3,4,5]) i;
    insert into game.teams(code) values(c) on conflict do nothing; exit when found; end loop;
  insert into game.members(dev,code,pid,n) values(d,c,left(pid,24),nm) on conflict(dev) do update set code=c,pid=excluded.pid,n=excluded.n,joined=now();
  return c;
end $$;

create or replace function public.g_team_join(d text,s text,c text,pid text,n text) returns text language plpgsql security definer set search_path='' as $$
declare nm text:=game.clean(n,16);
begin
  perform game.auth(d,s); if nm='' or game.unsafe(nm) then raise exception 'bad name'; end if;
  perform 1 from game.teams t where t.code=c for update; if not found then return 'none'; end if;
  if (select count(*) from game.members m where m.code=c and m.dev<>d)>=30 then return 'full'; end if;
  insert into game.members(dev,code,pid,n) values(d,c,left(pid,24),nm) on conflict(dev) do update set code=c,pid=excluded.pid,n=excluded.n,joined=now();
  return 'ok';
end $$;

create or replace function public.g_team_leave(d text,s text) returns void language plpgsql security definer set search_path='' as $$
declare c text;
begin perform game.auth(d,s); delete from game.members where dev=d returning code into c;
  if c is not null and not exists(select 1 from game.members where code=c) then delete from game.teams where code=c; end if; end $$;

-- لا يقرأ المحادثة إلا أعضاء الفريق
create or replace function public.g_team_read(d text,s text) returns jsonb language plpgsql security definer set search_path='' as $$
declare c text;
begin
  perform game.auth(d,s); select code into c from game.members where dev=d; if c is null then return null; end if;
  return jsonb_build_object('code',c,'members',(select jsonb_agg(jsonb_build_object('u',m.dev,'n',m.n,'p',coalesce(p.p,0),
    'msgs',(select coalesce(jsonb_agg(jsonb_build_object('i',g.id::text,'x',g.x,'t',floor(extract(epoch from g.t)*1000)) order by g.id),'[]')
      from(select * from game.msgs z where z.code=c and z.dev=m.dev and not z.hidden order by z.id desc limit 30) g)))
    from game.members m left join game.players p on p.dev=m.dev and p.pid=m.pid where m.code=c));
end $$;

create or replace function public.g_team_say(d text,s text,x text) returns text language plpgsql security definer set search_path='' as $$
declare c text; y text:=game.clean(x,200);
begin
  perform game.auth(d,s); select code into c from game.members where dev=d for update; if c is null then return 'none'; end if;
  if y='' or game.unsafe(y) then return 'bad'; end if;
  if (select count(*) from game.msgs m where m.dev=d and m.t>now()-interval '10 seconds')>=5 then return 'slow'; end if;
  insert into game.msgs(code,dev,x) values(c,d,y);
  delete from game.msgs m where m.code=c and (m.t<now()-interval '30 days' or m.id<=(select z.id from game.msgs z where z.code=c order by z.id desc offset 300 limit 1));
  return 'ok';
end $$;

-- الإبلاغ: تُخفى الرسالة بعد 3 بلاغات من أجهزة مختلفة، والاسم بعد 5
create or replace function public.g_report(d text,s text,kind text,ref text) returns void language plpgsql security definer set search_path='' as $$
declare b text;
begin
  perform game.auth(d,s);
  if (select count(*) from game.reports r where r.dev=d and r.t>now()-interval '1 day')>=30 then return; end if;
  if kind='msg' and ref~'^\d{1,18}$' then
    select m.x into b from game.msgs m join game.members k on k.code=m.code and k.dev=d where m.id=ref::bigint and m.dev<>d;
  elsif kind='name' then select p.n into b from game.players p where p.dev||'_'||p.pid=ref and p.dev<>d; end if;
  if b is null then return; end if;
  insert into game.reports(dev,kind,ref,body) values(d,kind,ref,b) on conflict do nothing;
  if kind='msg' and (select count(*) from game.reports r where r.kind='msg' and r.ref=g_report.ref)>=3 then update game.msgs set hidden=true where id=ref::bigint;
  elsif kind='name' and (select count(*) from game.reports r where r.kind='name' and r.ref=g_report.ref)>=5 then update game.players set hidden=true where dev||'_'||pid=ref; end if;
end $$;

-- حذف كل بيانات الجهاز بطلب اللاعب
create or replace function public.g_forget(d text,s text) returns void language plpgsql security definer set search_path='' as $$
begin perform game.auth(d,s); delete from game.devices where id=d; end $$;

revoke execute on all functions in schema game from public;
do $$ declare f regprocedure; begin for f in select p.oid::regprocedure from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname like 'g\_%' loop
  execute format('revoke execute on function %s from public',f);
  if exists(select 1 from pg_roles where rolname='anon') then execute format('grant execute on function %s to anon',f); end if; end loop; end $$;
