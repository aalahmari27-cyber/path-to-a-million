-- اسم اللاعب فريد بين كل اللاعبين. nkey يوحّد الأسماء المتشابهة: الحروف الكبيرة والصغيرة، والمسافات والرموز، والتشكيل والهمزات
create table if not exists game.names(k text primary key, dev text not null references game.devices(id) on delete cascade, pid text not null, at timestamptz not null default now());
create index if not exists names_own on game.names(dev,pid);
alter table game.names enable row level security;
create or replace function game.nkey(n text) returns text language sql immutable set search_path='' as $$
  with a as(select lower(normalize(coalesce(n,''),NFKD)) x),
  b as(select translate(regexp_replace(x,'[\u0300-\u036f\u0640\u064b-\u065f\u0670\u200b-\u200f\u202a-\u202e\u2060-\u206f\ufe0e\ufe0f\ufeff\s_.,''"`!*~|+=:;/\\()<>\[\]{}-]','','g'),'ٱىةیک٠١٢٣٤٥٦٧٨٩۰۱۲۳۴۵۶۷۸۹','ايهيك01234567890123456789') y from a),
  c as(select regexp_replace(y,'[\u2600-\u27bf\U0001f000-\U0001faff]','','g') z,y from b)
  select case when z<>'' then z when y<>'' then y else '' end from c $$;
-- حجز الاسم لصاحبه. الاسم الذي حُجز ولم يلعب صاحبه خلال 180 يومًا يعود متاحًا
create or replace function game.claim(d text,p text,n text,take boolean) returns boolean language plpgsql security definer set search_path='' as $$
declare q text:=game.nkey(n); o game.names;
begin
  if q='' then return false; end if;
  select * into o from game.names where k=q;
  if found and (o.dev<>d or o.pid<>p) then
    if o.at>now()-interval '180 days' or exists(select 1 from game.players x where x.dev=o.dev and x.pid=o.pid) then return false; end if;
    if take then delete from game.names where k=q; end if;
  elsif found then
    if take then delete from game.names where dev=d and pid=p and k<>q; end if; return true;
  end if;
  if take then
    insert into game.names(k,dev,pid) values(q,d,p) on conflict(k) do nothing; if not found then return false; end if;
    delete from game.names where dev=d and pid=p and k<>q;
  end if;
  return true;
end $$;
create or replace function public.g_name(d text,s text,pid text,n text,take boolean default false) returns text language plpgsql security definer set search_path='' as $$
declare v text:=game.clean(n,16);
begin
  perform game.auth(d,s);
  if v='' or game.nkey(v)='' or game.unsafe(v) or coalesce(pid,'')!~'^[a-z0-9]{4,24}$' then return 'bad'; end if;
  if take and (select count(*) from game.names x where x.dev=d and x.pid<>g_name.pid)>=20 then return 'bad'; end if;
  return case when game.claim(d,pid,v,take) then 'ok' else 'used' end;
end $$;
-- حماية أخيرة: لا يدخل اللائحة اسم محجوز لغير صاحبه
create or replace function game.name_guard() returns trigger language plpgsql security definer set search_path='' as $$
begin
  if not game.claim(new.dev,new.pid,new.n,true) then if tg_op='INSERT' then return null; end if; new.n:=old.n; end if;
  return new;
end $$;
drop trigger if exists name_guard on game.players;
create trigger name_guard before insert or update of n on game.players for each row execute function game.name_guard();
insert into game.names(k,dev,pid) select distinct on(game.nkey(n)) game.nkey(n),dev,pid from game.players where game.nkey(n)<>'' order by game.nkey(n),at on conflict do nothing;
revoke execute on function game.nkey(text),game.claim(text,text,text,boolean),game.name_guard() from public;
revoke execute on function public.g_name(text,text,text,text,boolean) from public;
grant execute on function public.g_name(text,text,text,text,boolean) to anon;
