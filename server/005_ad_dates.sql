-- المعلن يختار يوم البداية (خلال 30 يومًا)، والمدة شهر واحد. السعر يُثبَّت عند إرسال الطلب، فلا يتأثر برفع الأسعار لاحقًا
alter table game.ad_orders add column if not exists want date;
create or replace function game.ad_from(o game.ad_orders) returns timestamptz language sql stable set search_path='' as $$
  select greatest(coalesce(o.starts,now()),coalesce(o.want::timestamp at time zone 'Asia/Riyadh',now())) $$;
create or replace function game.ad_view(o game.ad_orders) returns jsonb language sql stable set search_path='' as $$
  select jsonb_build_object('id',o.id,'st',case when o.st='live' and o.ends<=now() then 'ended' else o.st end,'why',o.why,'space',o.space,'shop',o.shop,'price',o.price,
    'from',coalesce(o.starts,game.ad_from(o)),'ends',coalesce(o.ends,game.ad_from(o)+interval '1 month'),'inv',o.inv,'url',o.inv_url,'inv_at',o.inv_at) $$;
create or replace function public.g_ads(d text default null,s text default null) returns jsonb language sql stable security definer set search_path='' as $$
  select coalesce(jsonb_agg(jsonb_build_object('id',o.id,'shop',o.shop,'text',o.body,'link',o.link,'img',o.img,'place',o.space,'from',to_char(o.starts-interval '1 day','YYYY-MM-DD'),'to',to_char(o.ends,'YYYY-MM-DD')) order by o.id),'[]')
  from game.ad_orders o where o.st='live' and o.starts<=now() and o.ends>now() $$;
create or replace function public.a_new(o jsonb,ip text) returns jsonb language plpgsql security definer set search_path='' as $$
declare r game.ad_orders; t text:=replace(gen_random_uuid()::text||gen_random_uuid()::text,'-',''); p game.ad_spaces; w date; today date:=(now() at time zone 'Asia/Riyadh')::date;
begin
  if not (select open from game.ad_conf) then return '{"err":"closed"}'; end if;
  begin w:=nullif(o->>'from','')::date; exception when others then return '{"err":"bad"}'; end;
  if w<today or w>today+31 then return '{"err":"bad"}'; end if;
  perform pg_advisory_xact_lock(771);
  delete from game.ad_orders x where x.st in('check','failed','rejected') and x.made<now()-interval '30 days';
  if (select count(*) from game.ad_orders x where x.ip=a_new.ip and x.made>now()-interval '1 day')>=6
    or (select count(*) from game.ad_orders x where x.made>now()-interval '1 day')>=150 then return '{"err":"slow"}'; end if;
  select * into p from game.ad_spaces z where z.space=o->>'space'; if not found then return '{"err":"bad"}'; end if;
  if game.ad_used(p.space,null)>=p.cap then return '{"err":"full"}'; end if;
  insert into game.ad_orders(tok,ip,space,shop,body,link,email,price,want) values(encode(sha256(t::bytea),'hex'),a_new.ip,p.space,o->>'shop',o->>'text',o->>'link',o->>'email',p.price,w) returning * into r;
  return jsonb_build_object('id',r.id,'tok',t);
end $$;
create or replace function public.a_paid(i uuid,n text,amt int,cur text) returns boolean language plpgsql security definer set search_path='' as $$
begin
  update game.ad_orders o set st='live',paid_at=now(),starts=game.ad_from(o),ends=game.ad_from(o)+interval '1 month' where o.id=i and o.inv=n and o.st='approved' and o.price*100=amt and cur='SAR';
  return exists(select 1 from game.ad_orders o where o.id=i and o.inv=n and o.st='live');
end $$;
revoke execute on function game.ad_from(game.ad_orders) from public;
