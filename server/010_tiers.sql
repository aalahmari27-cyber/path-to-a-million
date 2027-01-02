-- ثلاثة مستويات (المطّلع، المثقف، النابغة)، لكل منها 10 مراحل ولائحة فائزين مستقلة
-- t: نقاط اللاعب في كل مستوى. المرحلة تُجتاز بـ14 إجابة على الأقل، أي 130,000 نقطة، فلا يسبق رقم المرحلة ما تسمح به النقاط
alter table game.players add column if not exists t bigint[] not null default '{0,0,0}' check(array_length(t,1)=3);
create index if not exists players_t1 on game.players((t[1]) desc) where not hidden;
create index if not exists players_t2 on game.players((t[2]) desc) where not hidden;
create index if not exists players_t3 on game.players((t[3]) desc) where not hidden;
create or replace function public.g_submit(d text,s text,ps jsonb,cur text default null) returns jsonb language plpgsql security definer set search_path='' as $$
declare v jsonb; o game.players; nm text; pt bigint; lv int; cap bigint; cc text; tt bigint[]; r jsonb:='{}'; c int:=0;
begin
  perform game.auth(d,s);
  if jsonb_typeof(ps)<>'array' then raise exception 'bad list'; end if;
  for v in select * from jsonb_array_elements(ps) loop
    c:=c+1; exit when c>20;
    nm:=game.clean(v->>'n',16); continue when nm='' or game.unsafe(nm) or coalesce(v->>'i','')!~'^[a-z0-9]{4,24}$';
    pt:=greatest(0,least(coalesce((v->>'p')::numeric,0),1e15))::bigint/1000*1000; lv:=greatest(1,least(coalesce((v->>'l')::numeric,1),31))::int;
    cc:=case when v->>'co'~'^[A-Z]{2}$' then v->>'co' end;
    select array_agg(greatest(0,least(coalesce((v->'t'->>i)::numeric,0),1e15))::bigint/1000*1000 order by i) into tt from generate_series(0,2) i;
    select * into o from game.players where dev=d and pid=v->>'i' for update;
    if not found then
      continue when (select count(*) from game.players where dev=d)>=20;
      pt:=least(pt,5000000); tt:=array[least(tt[1],pt),least(tt[2],pt-least(tt[1],pt)),least(tt[3],greatest(0,pt-tt[1]-tt[2]))];
      insert into game.players(dev,pid,n,p,l,co,t) values(d,v->>'i',nm,pt,least(lv,pt/130000+1),cc,tt) on conflict do nothing;
    else
      cap:=floor(least(extract(epoch from now()-o.seen),1e8)*50000)::bigint;
      pt:=greatest(o.p,least(pt,(o.p+cap)/1000*1000));
      -- مجموع نقاط المستويات لا يتجاوز مجموع نقاط اللاعب
      tt:=array[greatest(o.t[1],tt[1]),greatest(o.t[2],tt[2]),greatest(o.t[3],tt[3])];
      if tt[1]+tt[2]+tt[3]>pt then tt:=o.t; end if;
      update game.players set n=nm,co=case when v?'co' then cc else co end,p=pt,t=tt,l=greatest(o.l,least(lv,pt/130000+1)),at=case when pt>o.p then now() else o.at end,
        seen=case when pt>o.p then now() else o.seen end where dev=d and pid=v->>'i';
    end if;
    r:=r||jsonb_build_object(v->>'i',pt);
    if v->>'i'=cur then update game.members set pid=cur,n=nm where dev=d; end if;
  end loop;
  return r;
end $$;
-- k: 0 لمجموع النقاط، و1 إلى 3 للائحة مستوى بعينه
drop function if exists public.g_top(text,text,text);
create or replace function public.g_top(d text,s text,pid text default null,k int default 0) returns jsonb language plpgsql security definer set search_path='' as $$
declare m game.players; n bigint; r jsonb; mp bigint;
begin
  perform game.auth(d,s); if k is null or k not between 0 and 3 then k:=0; end if;
  select jsonb_agg(jsonb_build_object('u',q.dev,'id',q.pid,'n',q.n,'p',q.p,'t',q.t,'l',q.l,'c',q.co,'at',floor(extract(epoch from q.at)*1000)) order by q.z desc,q.l desc,q.at) into r
    from(select x.*,case when g_top.k=0 then x.p else x.t[g_top.k] end z from game.players x where not x.hidden and case when g_top.k=0 then x.p else x.t[g_top.k] end>0 order by z desc,x.l desc,x.at limit 100) q;
  select * into m from game.players x where x.dev=d and x.pid=g_top.pid; mp:=case when k=0 then m.p else m.t[k] end;
  if mp>0 then select count(*)+1 into n from (select case when g_top.k=0 then x.p else x.t[g_top.k] end z,x.l,x.at from game.players x where not x.hidden) y where y.z>mp or y.z=mp and y.l>m.l or y.z=mp and y.l=m.l and y.at<m.at; end if;
  return jsonb_build_object('rows',coalesce(r,'[]'),'rank',n,'total',(select count(*) from game.players x where not x.hidden and case when g_top.k=0 then x.p else x.t[g_top.k] end>0));
end $$;
revoke execute on function public.g_top(text,text,text,int) from public;
grant execute on function public.g_top(text,text,text,int) to anon;
