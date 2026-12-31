-- Trạng thái chính của máy = tình trạng ngày gần nhất (tới hôm nay) ở Giờ, nhiên liệu, dù ai nhập, kể cả gửi bù sau khi mất sóng.
-- Chuyển từ migration 029 của web Hạ tầng. Khác với bản đó: Sửa chữa (H) thành "Hỏng" theo quy tắc FPL
-- (máy đã đặt "Đang sửa chữa" thì giữ nguyên), và "hôm nay" tính theo giờ Việt Nam.
-- L Hoạt động, C Chờ việc, H Hỏng, B Đang bảo dưỡng. Máy "Dừng sử dụng" giữ nguyên. Không xóa dữ liệu.
create or replace function public.tb_sync_eq_status() returns trigger
language plpgsql security definer set search_path to 'public' as $$
declare s text; t date := (now() at time zone 'Asia/Ho_Chi_Minh')::date;
begin
  if new.state is null or new.log_date > t then return null; end if;
  if exists (select 1 from public.tb_hour_logs h where h.equipment_id = new.equipment_id and h.state is not null
             and h.log_date > new.log_date and h.log_date <= t) then return null; end if;
  s := case new.state when 'L' then 'Hoạt động' when 'C' then 'Chờ việc' when 'H' then 'Hỏng' when 'B' then 'Đang bảo dưỡng' end;
  if s is null then return null; end if;
  update public.tb_equipment set status = s
   where id = new.equipment_id and status is distinct from 'Dừng sử dụng' and status is distinct from s
     and not (s = 'Hỏng' and status is not distinct from 'Đang sửa chữa');
  return null;
end $$;
drop trigger if exists tb_eq_status on public.tb_hour_logs;
create trigger tb_eq_status after insert or update of state, log_date on public.tb_hour_logs
  for each row execute function public.tb_sync_eq_status();
revoke all on function public.tb_sync_eq_status() from public, anon, authenticated;

-- Như ở 005, thêm: máy đang bảo dưỡng mà có phiếu "không chạy được" thì cũng chuyển sang Hỏng.
create or replace function public.tb_repair_status() returns trigger
language plpgsql security definer set search_path to 'public' as $$
declare eid uuid;
begin
  for eid in select distinct x from unnest(array[case when tg_op <> 'DELETE' then new.equipment_id end, case when tg_op <> 'INSERT' then old.equipment_id end]) x where x is not null loop
    if exists (select 1 from public.tb_repairs where equipment_id = eid and stopped and status <> 'xong') then
      if tg_op <> 'DELETE' and new.equipment_id = eid and new.stopped and new.status <> 'xong'
         and (tg_op = 'INSERT' or (old.stopped, old.status = 'xong', old.equipment_id) is distinct from (new.stopped, new.status = 'xong', new.equipment_id)) then
        update public.tb_equipment set status = 'Hỏng' where id = eid and status in ('Hoạt động', 'Chờ việc', 'Đang bảo dưỡng');
      end if;
    elsif tg_op <> 'INSERT' and old.equipment_id = eid and old.stopped and old.status <> 'xong' then
      update public.tb_equipment set status = 'Hoạt động' where id = eid and status = 'Hỏng';
    end if;
  end loop;
  return null;
end $$;
