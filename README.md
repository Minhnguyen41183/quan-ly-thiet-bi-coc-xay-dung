# Quản lý thiết bị · FECON Cọc và Xây dựng

Web quản lý thiết bị thi công của Công ty Cổ phần Cọc và Xây dựng FECON. Tách riêng hoàn toàn với web của công ty khác: mã nguồn, cơ sở dữ liệu và tài khoản đều riêng.

- `index.html`, `app.js`, `app.css`: trang web, không cần build. Khi sửa `app.js` hoặc `app.css` thì tăng số `?v=` trong `index.html`.
- `config.js`: địa chỉ và khóa công khai (publishable) của Supabase. Khóa này được phép công khai; dữ liệu được bảo vệ bằng đăng nhập và quyền (RLS).
- `logo/fecon.png`: logo trên web và biểu mẫu Excel. `icons/`: biểu tượng app.
- `vendor/`: thư viện Supabase, đọc ghi Excel và tạo mã QR.
- Cơ sở dữ liệu: dự án Supabase `quan-ly-thiet-bi-fecon-coc-xay-dung`, các bảng có tiền tố `tb_`. Cấu trúc nằm trong lịch sử migration của dự án; từ migration 005 có bản sao trong `supabase/`.
- Sao lưu: Quản trị, Nhập xuất Excel, mục 4, hoặc file báo cáo Excel ở mục 3 (sheet cuối `DuLieuKhoiPhuc` chứa đủ các bảng, trừ người dùng). Khôi phục: chọn một trong hai file đó ở mục 2. Thêm bảng mới thì thêm vào `BK_TABLES` và `RS` trong `app.js`. Tệp có chi phí và email người dùng, không đưa lên kho mã này.

- Hàm máy chủ `supabase/functions/tai-khoan`: Quản lý tạo tài khoản và đặt lại mật khẩu. Sửa tệp này thì phải triển khai lại lên Supabase (giữ `verify_jwt` bật); đưa mã lên GitHub không tự cập nhật hàm.

Người đăng ký đầu tiên tự động là Quản lý, những người tự đăng ký sau đó chờ Quản lý duyệt. Quản lý cũng tạo được tài khoản bằng email hoặc số điện thoại ở Quản trị, Người dùng, cài đặt. Tài khoản số điện thoại lưu dưới dạng email nội bộ `<số>@sdt.fecon-cxd.invalid`, không nhận được thư nên khi quên mật khẩu phải nhờ Quản lý đặt lại.
