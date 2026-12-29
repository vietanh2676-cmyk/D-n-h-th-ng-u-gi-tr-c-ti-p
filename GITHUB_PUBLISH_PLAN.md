# Lộ trình Publish dự án lên GitHub từng phần & từng ngày

> Lưu ý: Hiện tại máy chưa cài `git` (hoặc chưa thêm vào `PATH`). Sau khi cài Git (`winget install Git.Git`) và tạo repository trống trên GitHub, bạn chỉ cần chạy lần lượt theo từng ngày bên dưới.

## Khởi tạo Git & đồng bộ commit sẵn có (1 lần duy nhất)

Repo trên GitHub đã có sẵn 1 commit (`e602d98`, chứa file `README.md`). Chạy các lệnh sau để nối vào lịch sử hiện có mà không bị lỗi `non-fast-forward`:

```powershell
git init -b main
git remote add origin https://github.com/vietanh2676-cmyk/D-n-h-th-ng-u-gi-tr-c-ti-p.git
git fetch origin
git reset origin/main
```
*(Lệnh `git reset origin/main` giữ nguyên commit `e602d98` trên GitHub làm gốc và để toàn bộ file code local ở trạng thái unstaged để bạn commit từng ngày; `README.md` sẽ hiện là `modified` và chỉ được đẩy lên ở Ngày 5.)*

## Ngày 1 — Nền tảng Solution, Contracts & Hạ tầng Docker
```powershell
git add .gitignore .dockerignore Directory.Build.props NuGet.Config RealtimeAuction.sln docker/ docker-compose.yml src/BuildingBlocks/
git commit -m "feat: initialize .NET 10 solution, shared contracts, gRPC proto and Docker infra"
git push -u origin main
```

## Ngày 2 — Bid Validation gRPC Service & Unit Tests
```powershell
git add src/Services/BidValidation.Grpc/ tests/BidValidation.Tests/BidValidation.Tests.csproj tests/BidValidation.Tests/BidValidationRulesTests.cs tests/BidValidation.Tests/GrpcBidValidationTests.cs
git commit -m "feat(grpc): implement BidValidation gRPC service and validation tests"
git push
```

## Ngày 3 — Auction API, PostgreSQL Migrations & RabbitMQ Publisher
```powershell
git add src/Services/Auction.Api/
git commit -m "feat(api): add Auction.Api with Users, AuctionResults, EF migrations, FOR UPDATE locking and RabbitMQ publisher"
git push
```

## Ngày 4 — SignalR Auction Hub & Audit Worker
```powershell
git add src/Services/Auction.Hub/ src/Services/Audit.Worker/ tests/BidValidation.Tests/MessagingAndRealtimeTests.cs tests/BidValidation.Tests/ConcurrencyAndWinnerTests.cs
git commit -m "feat(realtime): add SignalR Auction.Hub, idempotent Audit.Worker with DLQ and concurrency tests"
git push
```

## Ngày 5 — Web Client, Tài liệu README & Hoàn thiện
```powershell
git add src/Clients/Auction.Web/ README.md docs/
git commit -m "feat(web): add realtime Auction.Web client and complete project documentation"
git push
```

## Lưu ý bảo mật trước khi push
- Không commit file `.env` (đã có trong `.gitignore`).
- Đổi mật khẩu mặc định `POSTGRES_PASSWORD` / `RABBITMQ_PASS` nếu triển khai môi trường thật.
