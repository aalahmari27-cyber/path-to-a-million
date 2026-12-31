-- فرق عالمية: ينضم أي لاعب بضغطة، حتى 5 لاعبين، والمحادثة فيها بعبارات جاهزة فقط
alter table game.teams add column if not exists open boolean not null default false;
create index if not exists teams_open on game.teams(made desc) where open;

-- حذف الفريق عند خروج آخر عضو منه
create or replace function game.sweep() returns trigger language plpgsql security definer set search_path='' as $$
begin
  if tg_op='DELETE' or old.code<>new.code then
    delete from game.teams t where t.code=old.code and not exists(select 1 from game.members m where m.code=old.code);
  end if; return null;
end $$;
drop trigger if exists members_sweep on game.members;
create trigger members_sweep after delete or update of code on game.members for each row execute function game.sweep();

create or replace function public.g_team_random(d text,s text,pid text,n text,skip text default null) returns text language plpgsql security definer set search_path='' as $$
declare c text; nm text:=game.clean(n,16);
begin
  perform game.auth(d,s); if nm='' or game.unsafe(nm) then raise exception 'bad name'; end if;
  select t.code into c from game.teams t where t.open and t.made>now()-interval '14 days' and t.code is distinct from skip
    and not exists(select 1 from game.members m where m.code=t.code and m.dev=d)
    and (select count(*) from game.members m where m.code=t.code)<5 order by t.made desc limit 1 for update of t skip locked;
  if c is not null and (select count(*) from game.members m where m.code=c)>=5 then c:=null; end if;
  if c is null then c:=public.g_team_make(d,s,pid,n); update game.teams set open=true where code=c;
  else insert into game.members(dev,code,pid,n) values(d,c,left(pid,24),nm) on conflict(dev) do update set code=c,pid=excluded.pid,n=excluded.n,joined=now(); end if;
  return c;
end $$;

create or replace function public.g_team_join(d text,s text,c text,pid text,n text) returns text language plpgsql security definer set search_path='' as $$
declare nm text:=game.clean(n,16); o boolean;
begin
  perform game.auth(d,s); if nm='' or game.unsafe(nm) then raise exception 'bad name'; end if;
  select t.open into o from game.teams t where t.code=c for update; if not found then return 'none'; end if;
  if (select count(*) from game.members m where m.code=c and m.dev<>d)>=(case when o then 5 else 30 end) then return 'full'; end if;
  insert into game.members(dev,code,pid,n) values(d,c,left(pid,24),nm) on conflict(dev) do update set code=c,pid=excluded.pid,n=excluded.n,joined=now();
  return 'ok';
end $$;

create or replace function public.g_team_say(d text,s text,x text) returns text language plpgsql security definer set search_path='' as $$
declare c text; o boolean; y text:=game.clean(x,200);
begin
  perform game.auth(d,s); select code into c from game.members where dev=d for update; if c is null then return 'none'; end if;
  select t.open into o from game.teams t where t.code=c;
  if y='' or game.unsafe(y) or (o and y!~'^#[1-8]$') then return 'bad'; end if;
  if (select count(*) from game.msgs m where m.dev=d and m.t>now()-interval '10 seconds')>=5 then return 'slow'; end if;
  insert into game.msgs(code,dev,x) values(c,d,y);
  delete from game.msgs m where m.code=c and (m.t<now()-interval '30 days' or m.id<=(select z.id from game.msgs z where z.code=c order by z.id desc offset 300 limit 1));
  return 'ok';
end $$;
revoke execute on function game.sweep() from public;
revoke execute on function public.g_team_random(text,text,text,text,text) from public;
grant execute on function public.g_team_random(text,text,text,text,text) to anon;

-- جولات الفريق: الجولة رقم r لها الأسئلة نفسها عند كل الأعضاء، وكل لاعب يراها بلغته
create table if not exists game.rounds(
  code text not null references game.teams(code) on delete cascade, dev text not null references game.devices(id) on delete cascade,
  r int not null, n text not null, c int, t timestamptz not null default now(), primary key(code,dev,r));
create index if not exists rounds_dev on game.rounds(dev);
alter table game.rounds enable row level security;

-- يبدأ العضو جولته التالية، والمنضم حديثًا يبدأ من أحدث جولة للفريق. لا تُلعب الجولة مرتين
create or replace function public.g_round_start(d text,s text) returns int language plpgsql security definer set search_path='' as $$
declare m game.members; k int;
begin
  perform game.auth(d,s); select * into m from game.members where dev=d for update; if not found then return null; end if;
  if (select count(*) from game.rounds x where x.dev=d and x.t>now()-interval '1 minute')>=6 then raise exception 'slow down'; end if;
  select max(x.r)+1 into k from game.rounds x where x.code=m.code and x.dev=d;
  if k is null then select coalesce(max(x.r),1) into k from game.rounds x where x.code=m.code; end if;
  insert into game.rounds(code,dev,r,n) values(m.code,d,k,m.n); return k;
end $$;

create or replace function public.g_round_done(d text,s text,code text,r int,c int) returns void language plpgsql security definer set search_path='' as $$
begin perform game.auth(d,s);
  update game.rounds x set c=least(10,greatest(0,g_round_done.c)) where x.dev=d and x.code=g_round_done.code and x.r=g_round_done.r and x.c is null; end $$;

create or replace function public.g_team_read(d text,s text) returns jsonb language plpgsql security definer set search_path='' as $$
declare k text;
begin
  perform game.auth(d,s); select m.code into k from game.members m where m.dev=d; if k is null then return null; end if;
  return jsonb_build_object('code',k,'open',(select t.open from game.teams t where t.code=k),
    'rounds',(select coalesce(jsonb_agg(jsonb_build_object('r',x.r,'u',x.dev,'n',x.n,'c',case when x.c is null and x.t<now()-interval '15 minutes' then 0 else x.c end)),'[]')
      from game.rounds x where x.code=k and x.r>(select max(y.r)-5 from game.rounds y where y.code=k)),
    'members',(select jsonb_agg(jsonb_build_object('u',m.dev,'n',m.n,'j',floor(extract(epoch from m.joined)*1000),'p',coalesce(p.p,0),
    'msgs',(select coalesce(jsonb_agg(jsonb_build_object('i',g.id::text,'x',g.x,'t',floor(extract(epoch from g.t)*1000)) order by g.id),'[]')
      from(select * from game.msgs z where z.code=k and z.dev=m.dev and not z.hidden order by z.id desc limit 30) g)))
    from game.members m left join game.players p on p.dev=m.dev and p.pid=m.pid where m.code=k));
end $$;
revoke execute on function public.g_round_start(text,text), public.g_round_done(text,text,text,int,int) from public;
grant execute on function public.g_round_start(text,text), public.g_round_done(text,text,text,int,int) to anon;
