-- إعلانات حسب الدولة: اللاعب المنفرد يرى إعلانات دولته، والفريق يرى إعلانات دول أعضائه
-- co: الدولة المستهدفة (فارغ = كل الدول). geo: الدولة التي يلعب منها عضو الفريق، وتُحذف عند مغادرته
alter table game.ad_orders add column if not exists co text check(co ~ '^[A-Z]{2}$');
alter table game.members add column if not exists geo text check(geo ~ '^[A-Z]{2}$');
-- الدولة من الشبكة (رمز من حرفين فقط، دون حفظ عنوان الإنترنت)، وإلا فمن اختيار اللاعب
create or replace function game.here(alt text) returns text language plpgsql stable set search_path='' as $$
declare c text;
begin
  begin c:=upper(nullif(current_setting('request.headers',true),'')::json->>'cf-ipcountry'); exception when others then c:=null; end;
  if c!~'^[A-Z]{2}$' or c in('XX','T1') then c:=null; end if;
  return coalesce(c,case when alt~'^[A-Z]{2}$' then alt end);
end $$;
create or replace function public.g_geo(d text,s text,alt text default null) returns jsonb language plpgsql security definer set search_path='' as $$
declare c text:=game.here(alt); k text;
begin
  perform game.auth(d,s);
  update game.members m set geo=c where m.dev=d and m.geo is distinct from c;
  select m.code into k from game.members m where m.dev=d;
  return jsonb_build_object('me',c,'team',coalesce((select jsonb_agg(distinct m.geo) from game.members m where m.code=k and m.geo is not null),'[]'));
end $$;
create or replace function public.g_ads(d text default null,s text default null) returns jsonb language sql stable security definer set search_path='' as $$
  select coalesce(jsonb_agg(jsonb_build_object('id',o.id,'shop',o.shop,'text',o.body,'link',o.link,'img',o.img,'place',o.space,'co',o.co,'from',to_char(o.starts-interval '1 day','YYYY-MM-DD'),'to',to_char(o.ends,'YYYY-MM-DD')) order by o.id),'[]')
  from game.ad_orders o where o.st='live' and o.starts<=now() and o.ends>now() $$;
revoke execute on function game.here(text) from public;
revoke execute on function public.g_geo(text,text,text) from public;
grant execute on function public.g_geo(text,text,text) to anon;
