-- Thợ vận hành báo hỏng và kiểm tra trước ca; mốc sao lưu gần nhất.
-- Không sửa hay xóa dữ liệu đang có.

alter table public.tb_settings add column if not exists last_backup_at timestamptz;

-- stopped = máy hỏng không chạy được
alter table public.tb_repairs add column if not exists stopped boolean not null default false;

-- Trạng thái máy đi theo phiếu hỏng: có phiếu "không chạy được" chưa xong thì máy là Hỏng; xong hoặc xóa hết thì về Hoạt động.
-- Không đụng tới máy đã được đặt Đang sửa chữa hoặc Dừng sử dụng.
create or replace function public.tb_repair_status() returns trigger
language plpgsql security definer set search_path to 'public' as $$
declare eid uuid;
begin
  for eid in select distinct x from unnest(array[case when tg_op <> 'DELETE' then new.equipment_id end, case when tg_op <> 'INSERT' then old.equipment_id end]) x where x is not null loop
    if exists (select 1 from public.tb_repairs where equipment_id = eid and stopped and status <> 'xong') then
      if tg_op <> 'DELETE' and new.equipment_id = eid and new.stopped and new.status <> 'xong'
         and (tg_op = 'INSERT' or (old.stopped, old.status = 'xong', old.equipment_id) is distinct from (new.stopped, new.status = 'xong', new.equipment_id)) then
        update public.tb_equipment set status = 'Hỏng' where id = eid and status in ('Hoạt động', 'Chờ việc');
      end if;
    elsif tg_op <> 'INSERT' and old.equipment_id = eid and old.stopped and old.status <> 'xong' then
      update public.tb_equipment set status = 'Hoạt động' where id = eid and status = 'Hỏng';
    end if;
  end loop;
  return null;
end $$;
drop trigger if exists tb_repair_status on public.tb_repairs;
create trigger tb_repair_status after insert or delete or update of stopped, status, equipment_id on public.tb_repairs
  for each row execute function public.tb_repair_status();

-- Báo hỏng: tạo phiếu "Chờ sửa", chưa có chi phí. Gửi lại cùng id thì không ghi trùng.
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
  insert into public.tb_repairs (id, equipment_id, repair_date, meter, title, note, status, reported_by, site, stopped)
  values (rid, e.id, d, m, t, left(nullif(btrim(p->>'note'), ''), 1000), 'cho', n, nullif(btrim(e.site), ''), st)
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

-- Kiểm tra trước ca: danh sách mục không đạt; rỗng là đạt.
create or replace function public.tb_vh_check(p jsonb) returns void
language plpgsql security definer set search_path to 'public' as $$
declare e public.tb_equipment; cid uuid := (p->>'id')::uuid; d date := (p->>'check_date')::date; n text := left(btrim(p->>'checked_by'), 80); bad text[];
begin
  e := public.tb_vh_guard((p->>'equipment_id')::uuid, d, n);
  if cid is null then raise exception 'Thiếu mã phiếu'; end if;
  if jsonb_typeof(p->'failed') is distinct from 'array' then raise exception 'Thiếu kết quả kiểm tra'; end if;
  if jsonb_array_length(p->'failed') > 60 then raise exception 'Quá nhiều mục'; end if;
  select coalesce(array_agg(left(x, 200)), '{}') into bad from jsonb_array_elements_text(p->'failed') x;
  insert into public.tb_checks (id, equipment_id, check_date, ok, failed, note, checked_by)
  values (cid, e.id, d, cardinality(bad) = 0, bad, left(nullif(btrim(p->>'note'), ''), 500), n)
  on conflict (id) do nothing;
end $$;

-- Phiếu hỏng chưa xong và kết quả kiểm tra gần đây cho màn hình của thợ (không có chi phí).
create or replace function public.tb_vh_extra() returns jsonb
language plpgsql stable security definer set search_path to 'public' as $$
begin
  if public.tb_my_role() is distinct from 'van_hanh' then raise exception 'Tài khoản này không phải tài khoản Thợ vận hành'; end if;
  return jsonb_build_object(
    'open', (select coalesce(jsonb_agg(jsonb_build_object('id', r.id, 'equipment_id', r.equipment_id, 'repair_date', r.repair_date, 'title', r.title, 'stopped', r.stopped, 'status', r.status, 'reported_by', r.reported_by) order by r.repair_date), '[]')
      from public.tb_repairs r join public.tb_equipment e on e.id = r.equipment_id where r.status <> 'xong' and e.is_main and public.tb_can_co(e.company_id)),
    'checks', (select coalesce(jsonb_agg(jsonb_build_object('id', c.id, 'equipment_id', c.equipment_id, 'check_date', c.check_date, 'ok', c.ok, 'failed', c.failed, 'checked_by', c.checked_by) order by c.created_at), '[]')
      from public.tb_checks c join public.tb_equipment e on e.id = c.equipment_id where c.check_date >= current_date - 1 and e.is_main and public.tb_can_co(e.company_id)));
end $$;

revoke all on function public.tb_vh_report(jsonb), public.tb_vh_check(jsonb), public.tb_vh_extra() from public, anon;
revoke all on function public.tb_repair_status() from public, anon, authenticated;
grant execute on function public.tb_vh_report(jsonb), public.tb_vh_check(jsonb), public.tb_vh_extra() to authenticated;
