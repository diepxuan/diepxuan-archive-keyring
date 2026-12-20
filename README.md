# diepxuan-archive-keyring

DiepXuan PPA archive keyring.

## Nội dung package

Package chỉ ship **một file** — keyring công khai của DiepXuan PPA:

```text
/usr/share/keyrings/diepxuan.gpg
```

Key:

```text
Key ID:      7E0EC917A5074BD3
Fingerprint: C8BD 5D6C 638E 8A11 9389 2926 7E0E C917 A507 4BD3
```

Keyring là **file tĩnh** trong repo nguồn (`src/keyrings/diepxuan.gpg`), không
sinh từ secret key trong CI. Lý do: `expire 0 / save` trên secret key ký lại
binding signature theo thời gian chạy; APT trên Debian 13 dùng sqv (Sequoia)
đòi binding phải có hiệu lực tại thời điểm chữ ký InRelease, nên keyring đổi
binding giữa các lần build sẽ làm client còn giữ InRelease cũ báo
`No binding signature at time ...`.

## Package KHÔNG làm gì

- Không ship `etc/apt/sources.list.d/diepxuan.list`. File này thuộc `install.sh`
  ở repo `diepxuan/ppa`; cài/upgrade package không ghi đè, không xoá nó.
- Không tải key từ `packages.microsoft.com`; đó là việc của package
  `diepxuan-repositories`.
- Không thêm APT source. Cấu hình PPA: chạy `install.sh` của `diepxuan/ppa`.

## Cài đặt

Cài keyring khi PPA đã được cấu hình:

```bash
sudo apt install diepxuan-archive-keyring
```

`install.sh` của `diepxuan/ppa` dùng chính package này để cài keyring, nên
không cần cài tay.

## Kiểm tra

```bash
gpg --show-keys --with-fingerprint --keyid-format long \
  /usr/share/keyrings/diepxuan.gpg
```

## License

MIT - See LICENSE file for details.

## Author

Tran Ngoc Duc <ductn@diepxuan.com>
DiepXuan Co., Ltd
