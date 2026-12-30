-- Tính năng chuyển từ web Hạ tầng (migration 026, 027, 028 của web đó), khớp với quy tắc báo hỏng của FPL.
-- Không xóa dữ liệu đang có.

-- chi phí bảo dưỡng chỉ gồm dầu động cơ, lọc động cơ, lọc nhiên liệu thay tại kỳ C1/C2.
-- Dòng nào đánh dấu cost_sc = true thì chi phí của dòng đó tính vào chi phí sửa chữa của máy
-- (dầu thủy lực, lọc thủy lực, lọc gió... thay ngoài kỳ C1/C2). Tổng chi phí mỗi máy không đổi.
alter table public.tb_maintenance add column if not exists cost_sc boolean not null default false;
comment on column public.tb_maintenance.cost_sc is 'true: chi phí dòng này tính vào sửa chữa, không tính bảo dưỡng';

create or replace function public.tb_efficiency(p_from date, p_to date)
returns table (equipment_id uuid, hours numeric, logged_days int, down_days numeric,
               repair_cost numeric, maint_cost numeric, repair_count int, fuel numeric,
               l_days int, c_days int, h_days int, b_days int)
language sql stable set search_path = public as $$
  select e.id,
    greatest(0, coalesce(t.m_end - coalesce(t.m_before, t.m_first), 0)),
    coalesce(t.n, 0),
    greatest(coalesce(t.h_days, 0), coalesce(r.down, 0)),
    coalesce(r.cost, 0) + coalesce(mt.sc, 0), coalesce(mt.cost, 0), coalesce(r.n, 0), coalesce(t.fuel, 0),
    coalesce(t.l_days, 0), coalesce(t.c_days, 0), coalesce(t.h_days, 0), coalesce(t.b_days, 0)
  from public.tb_equipment e
  left join lateral (
    select
      (select meter from public.tb_hour_logs h where h.equipment_id = e.id and h.meter > 0
         and h.log_date < p_from order by log_date desc limit 1) m_before,
      (select meter from public.tb_hour_logs h where h.equipment_id = e.id and h.meter > 0
         and h.log_date between p_from and p_to order by log_date asc limit 1) m_first,
      (select meter from public.tb_hour_logs h where h.equipment_id = e.id and h.meter > 0
         and h.log_date between p_from and p_to order by log_date desc limit 1) m_end,
      (select count(*) from public.tb_hour_logs h where h.equipment_id = e.id
         and h.log_date between p_from and p_to)::int n,
      (select count(*) filter (where h.state = 'L') from public.tb_hour_logs h where h.equipment_id = e.id
         and h.log_date between p_from and p_to)::int l_days,
      (select count(*) filter (where h.state = 'C') from public.tb_hour_logs h where h.equipment_id = e.id
         and h.log_date between p_from and p_to)::int c_days,
      (select count(*) filter (where h.state = 'H') from public.tb_hour_logs h where h.equipment_id = e.id
         and h.log_date between p_from and p_to)::int h_days,
      (select count(*) filter (where h.state = 'B') from public.tb_hour_logs h where h.equipment_id = e.id
         and h.log_date between p_from and p_to)::int b_days,
      (select sum(fuel) from public.tb_hour_logs h where h.equipment_id = e.id
         and h.log_date between p_from and p_to) fuel
  ) t on true
  left join lateral (
    select sum(x.labor_cost + coalesce((select sum(i.qty * i.unit_price) from public.tb_repair_items i
             where i.repair_id = x.id), 0)) cost,
           sum(x.down_days) down, count(*)::int n
    from public.tb_repairs x where x.equipment_id = e.id and x.repair_date between p_from and p_to
  ) r on true
  left join lateral (
    select sum(cost) filter (where not x.cost_sc) cost, sum(cost) filter (where x.cost_sc) sc from public.tb_maintenance x
    where x.equipment_id = e.id and x.done_date between p_from and p_to
  ) mt on true
$$;
grant execute on function public.tb_efficiency(date, date) to authenticated;
revoke execute on function public.tb_efficiency(date, date) from public, anon;

-- kiểm định, bảo hiểm hết hạn nhưng chưa cần mua: ghi 'Mua khi có dự án mới', không báo ở dashboard
alter table public.tb_equipment add column if not exists kd_wait boolean not null default false;
alter table public.tb_equipment add column if not exists bh_wait boolean not null default false;

-- báo hỏng máy vẫn chạy (trạng thái hd = Hoạt động), ngày bắt đầu dừng máy để web tự tính số ngày dừng
alter table public.tb_repairs drop constraint if exists tb_repairs_status_check;
alter table public.tb_repairs add constraint tb_repairs_status_check check (status = any (array['hd','cho','dang','xong']));
alter table public.tb_repairs add column if not exists stop_date date;

-- Trạng thái phiếu quyết định máy có dừng hay không: Chờ sửa, Đang sửa = không chạy được; Hoạt động = vẫn chạy.
-- Nhờ đó máy tự chuyển Hỏng / Hoạt động (trigger tb_repair_status ở 005) theo đúng một ô Trạng thái.
create or replace function public.tb_repair_stopped() returns trigger
language plpgsql set search_path to 'public' as $$
begin
  if new.status <> 'xong' then new.stopped := new.status in ('cho', 'dang'); end if;
  return new;
end $$;
drop trigger if exists tb_repair_stopped on public.tb_repairs;
create trigger tb_repair_stopped before insert or update on public.tb_repairs
  for each row execute function public.tb_repair_stopped();
revoke all on function public.tb_repair_stopped() from public, anon, authenticated;

-- Phiếu cũ "Chờ sửa" nhưng máy vẫn chạy được chuyển sang trạng thái mới.
update public.tb_repairs set status = 'hd' where status = 'cho' and not stopped;
update public.tb_repairs set stop_date = repair_date where status in ('cho', 'dang') and stop_date is null;

-- Báo hỏng: không chạy được thì phiếu Chờ sửa, vẫn chạy thì phiếu Hoạt động; chưa có chi phí. Gửi lại cùng id thì không ghi trùng.
-- Không chạy được: tình trạng ngày đó là Sửa chữa (H). Vẫn chạy được: giữ Hoạt động, chỉ ghi thêm ghi chú.
create or replace function public.tb_vh_report(p jsonb) returns void
language plpgsql security definer set search_path to 'public' as $$
declare e public.tb_equipment; rid uuid := (p->>'id')::uuid; d date := (p->>'repair_date')::date; m numeric := (p->>'meter')::numeric; st boolean := (p->>'stopped')::boolean;
  t text := left(btrim(coalesce(p->>'title', '')), 300); n text := left(btrim(p->>'reported_by'), 80); nt text; done integer;
begin
  e := public.tb_vh_guard((p->>'equipment_id')::uuid, d, n);
  if rid is null then raise exception 'Thiếu mã phiếu'; end if;
  if st is null then raise exception 'Chọn máy còn chạy được hay không'; end if;
  if length(t) < 3 then raise exception 'Ghi máy hỏng gì'; end if;
  perform public.tb_vh_meter(e.id, d, m);
  insert into public.tb_repairs (id, equipment_id, repair_date, meter, title, note, status, reported_by, site, stopped, stop_date)
  values (rid, e.id, d, m, t, left(nullif(btrim(p->>'note'), ''), 1000), case when st then 'cho' else 'hd' end, n, nullif(btrim(e.site), ''), st, case when st then d end)
  on conflict (id) do nothing;
  get diagnostics done = row_count;
  if done = 0 then return; end if;
  nt := left(case when st then 'Hỏng, không chạy được: ' else 'Hỏng, vẫn chạy: ' end || t, 500);
  if st or m is not null then
    insert into public.tb_hour_logs as h (equipment_id, log_date, meter, state, note, entered_by, updated_at)
    values (e.id, d, m, case when st then 'H' else 'L' end, nt, n, now())
    on conflict (equipment_id, log_date) do update set meter = coalesce(excluded.meter, h.meter), state = case when st then 'H' else h.state end,
      note = left(concat_ws('; ', h.note, excluded.note), 500), entered_by = excluded.entered_by, updated_at = now();
  else
    update public.tb_hour_logs h set note = left(concat_ws('; ', h.note, nt), 500), updated_at = now() where h.equipment_id = e.id and h.log_date = d;
  end if;
end $$;
