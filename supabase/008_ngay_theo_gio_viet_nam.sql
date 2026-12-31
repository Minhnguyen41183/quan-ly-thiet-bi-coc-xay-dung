-- Máy chủ chạy giờ quốc tế, nên từ 0h đến 7h sáng giờ Việt Nam "hôm nay" của máy chủ còn là hôm qua.
-- Trạng thái máy (007) và khai báo của thợ (tb_vh_guard) đã dùng giờ Việt Nam; phần này sửa các chỗ còn lại.
alter function public.tb_monthly_hours(uuid, integer) set timezone to 'Asia/Ho_Chi_Minh'; -- giờ chạy theo tháng: sáng mùng 1 vẫn thiếu tháng mới
alter function public.tb_merge_project(text, text) set timezone to 'Asia/Ho_Chi_Minh';    -- ngày đóng, ghi chú khi gộp dự án
alter function public.tb_vh_core() set timezone to 'Asia/Ho_Chi_Minh';                    -- số đã khai 14 ngày gần đây
alter function public.tb_vh_extra() set timezone to 'Asia/Ho_Chi_Minh';                   -- kiểm tra trước ca từ hôm qua
alter table public.tb_checks alter column check_date set default (now() at time zone 'Asia/Ho_Chi_Minh')::date;
alter table public.tb_stock_docs alter column doc_date set default (now() at time zone 'Asia/Ho_Chi_Minh')::date;
alter table public.tb_stock_moves alter column move_date set default (now() at time zone 'Asia/Ho_Chi_Minh')::date;
alter table public.tb_transfers alter column move_date set default (now() at time zone 'Asia/Ho_Chi_Minh')::date;
