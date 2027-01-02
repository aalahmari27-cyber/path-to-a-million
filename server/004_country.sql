-- الدولة الاختيارية بجانب اسم اللاعب في الترتيب العالمي. النسخ القديمة من التطبيق لا ترسلها فتبقى كما هي
alter table game.players add column if not exists co text check(co ~ '^[A-Z]{2}$');
create or replace function public.g_submit(d text,s text,ps jsonb,cur text default null) returns jsonb language plpgsql security definer set search_path='' as $$
declare v jsonb; o game.players; nm text; pt bigint; lv int; cap bigint; cc text; r jsonb:='{}'; c int:=0;
begin
  perform game.auth(d,s);
  if jsonb_typeof(ps)<>'array' then raise exception 'bad list'; end if;
  for v in select * from jsonb_array_elements(ps) loop
    c:=c+1; exit when c>20;
    nm:=game.clean(v->>'n',16); continue when nm='' or game.unsafe(nm) or coalesce(v->>'i','')!~'^[a-z0-9]{4,24}$';
    pt:=greatest(0,least(coalesce((v->>'p')::numeric,0),1e15))::bigint/1000*1000; lv:=greatest(1,least(coalesce((v->>'l')::numeric,1),100000))::int;
    cc:=case when v->>'co'~'^[A-Z]{2}$' then v->>'co' end;
    select * into o from game.players where dev=d and pid=v->>'i' for update;
    if not found then
      continue when (select count(*) from game.players where dev=d)>=20;
      pt:=least(pt,5000000);
      insert into game.players(dev,pid,n,p,l,co) values(d,v->>'i',nm,pt,least(lv,pt/1000000+1),cc) on conflict do nothing;
    else
      cap:=floor(least(extract(epoch from now()-o.seen),1e8)*50000)::bigint;
      pt:=greatest(o.p,least(pt,(o.p+cap)/1000*1000));
      update game.players set n=nm,co=case when v?'co' then cc else co end,p=pt,l=greatest(o.l,least(lv,pt/1000000+1)),at=case when pt>o.p then now() else o.at end,
        seen=case when pt>o.p then now() else o.seen end where dev=d and pid=v->>'i';
    end if;
    r:=r||jsonb_build_object(v->>'i',pt);
    if v->>'i'=cur then update game.members set pid=cur,n=nm where dev=d; end if;
  end loop;
  return r;
end $$;
create or replace function public.g_top(d text,s text,pid text default null) returns jsonb language plpgsql security definer set search_path='' as $$
declare m game.players; k bigint; r jsonb;
begin
  perform game.auth(d,s);
  select jsonb_agg(jsonb_build_object('u',q.dev,'id',q.pid,'n',q.n,'p',q.p,'l',q.l,'c',q.co,'at',floor(extract(epoch from q.at)*1000)) order by q.p desc,q.l desc,q.at) into r
    from(select * from game.players where not hidden and p>0 order by p desc,l desc,at limit 100) q;
  select * into m from game.players x where x.dev=d and x.pid=g_top.pid;
  if found and m.p>0 then select count(*)+1 into k from game.players x where not x.hidden and (x.p>m.p or x.p=m.p and x.l>m.l or x.p=m.p and x.l=m.l and x.at<m.at); end if;
  return jsonb_build_object('rows',coalesce(r,'[]'),'rank',k,'total',(select count(*) from game.players where not hidden and p>0));
end $$;
