# Hệ thống Đấu giá Trực tuyến (Realtime Auction System)

Hệ thống đấu giá trực tuyến xây dựng theo kiến trúc **Microservices** trên **.NET 10**, đáp ứng đầy đủ công nghệ bắt buộc: **ASP.NET Core Minimal API**, **gRPC**, **RabbitMQ**, **SignalR**, **PostgreSQL**, **Web Application**, **Docker / Docker Compose** và **Logging tích hợp của .NET**.

## 1. Giới thiệu đề tài

Hệ thống cho phép nhiều người dùng cùng theo dõi một phiên đấu giá theo thời gian thực và gửi mức giá mới:
- Tạo, lên lịch và tra cứu phiên đấu giá.
- Theo dõi phiên đấu giá realtime (số người đang xem, giá mới, lịch sử trả giá, thông báo kết thúc).
- Gửi mức giá mới qua REST API → `Auction.Api` gọi `BidValidation.Grpc` (HTTP/2 gRPC) kiểm tra nghiệp vụ → khóa dòng PostgreSQL `SELECT ... FOR UPDATE` chống race condition → lưu DB và phát sự kiện `BidAccepted` (`bid.accepted`) lên RabbitMQ.
- `Auction.Hub` (SignalR) nhận sự kiện từ RabbitMQ và phát tức thì tới tất cả client trong phòng đấu giá.
- `Audit.Worker` nhận mọi sự kiện từ RabbitMQ và lưu lịch sử idempotent vào database tách biệt `audit_db` (có Dead Letter Queue).
- Khi hết thời gian (hoặc chốt sớm), `AuctionCloserService` (`FOR UPDATE SKIP LOCKED`) xác định người thắng cuộc, ghi nhận vào bảng `auction_results` và phát `AuctionClosedEvent`.

## 2. Kiến trúc hệ thống & Luồng giao tiếp

```mermaid
flowchart LR
    Web["Auction.Web (Web Client :8080)"]
    Api["Auction.Api (Minimal API :5000)"]
    Grpc["BidValidation.Grpc (gRPC :5001)"]
    Rmq["RabbitMQ (:5672 / UI :15672)"]
    Hub["Auction.Hub (SignalR :5002)"]
    Audit["Audit.Worker (:5003)"]
    AuctionDb[("PostgreSQL: auction_db")]
    AuditDb[("PostgreSQL: audit_db")]

    Web -->|"REST API (HTTP/JSON)"| Api
    Web <-->|"WebSocket (SignalR)"| Hub
    Web -.->|"Xem Audit Log"| Audit
    Api -->|"gRPC (HTTP/2 h2c)"| Grpc
    Api -->|"EF Core + Migrations + FOR UPDATE"| AuctionDb
    Api -->|"Publish Events (Topic Exchange)"| Rmq
    Rmq -->|"auction.hub.events"| Hub
    Rmq -->|"auction.audit.events (+ DLQ)"| Audit
    Audit -->|"EF Core + Migrations (Idempotent)"| AuditDb
```

### Danh sách các service

| Service | Vai trò | Port (Host) |
|---|---|---|
| `Auction.Web` | Web Application (HTML/CSS/JS + SignalR Client), mỗi tab đóng vai 1 người dùng | `8080` |
| `Auction.Api` | ASP.NET Core Minimal API (`/auctions`, `/api/auctions`, `/users`), gọi gRPC, lưu DB & chốt phiên tự động | `5000` |
| `BidValidation.Grpc` | gRPC Server (`bid_validation.proto`) kiểm tra nghiệp vụ trả giá | `5001` (gRPC), `5101` (health) |
| `Auction.Hub` | SignalR Hub (`/hubs/auction`) consume RabbitMQ và broadcast realtime + presence tracker | `5002` |
| `Audit.Worker` | Background worker consume RabbitMQ, lưu `audit_logs` & `bid_history` (idempotent + DLQ) | `5003` |
| `postgres` | `postgres:17-alpine` chạy 2 database tách biệt: `auction_db` và `audit_db` | `5432` |
| `rabbitmq` | `rabbitmq:4-management-alpine` | `5672` / `15672` |

## 3. Công nghệ sử dụng

- **Ngôn ngữ / Framework**: C#, .NET 10, ASP.NET Core Minimal API
- **Giao tiếp nội bộ**: gRPC (`Grpc.AspNetCore`, `Grpc.Net.ClientFactory`, `Google.Protobuf`)
- **Message Broker**: RabbitMQ 4 (`RabbitMQ.Client` 7.1.2)
- **Realtime**: ASP.NET Core SignalR
- **Database & ORM**: PostgreSQL 17, Entity Framework Core 10 (`Npgsql.EntityFrameworkCore.PostgreSQL`) + Migrations
- **Client**: Web Application (`Auction.Web`) + SignalR JS Client
- **Container**: Docker & Docker Compose
- **Logging & Testing**: .NET built-in `ILogger`, xUnit

## 4. Thiết kế Database (EF Core Migrations)

### `auction_db` (`Auction.Api`)
- **`users`**: `Id` (PK), `FullName`, `Email` (Unique), `CreatedAtUtc`
- **`auctions`**: `Id` (PK), `Title`, `Description`, `ImageUrl`, `StartingPrice`, `MinIncrement`, `CurrentPrice`, `TotalBids`, `HighestBidderId`, `HighestBidderName`, `WinnerId` (FK → `users.Id`), `WinnerName`, `WinningPrice`, `Status`, `StartTimeUtc`, `EndTimeUtc`, `CreatedAtUtc`, `ClosedAtUtc`, `CloseReason`
- **`bids`**: `Id` (PK), `AuctionId` (FK → `auctions.Id`), `BidderId` (FK → `users.Id`), `BidderName`, `Amount`, `PreviousPrice`, `Status` (`Accepted`), `PlacedAtUtc`
- **`auction_results`**: `Id` (PK), `AuctionId` (Unique FK → `auctions.Id`), `WinnerId` (FK → `users.Id`), `WinnerName`, `WinningPrice`, `EndTimeUtc`, `CloseReason`

### `audit_db` (`Audit.Worker`)
- **`audit_logs`**: `Id` (PK), `EventId` (Unique), `EventType`, `AuctionId`, `BidderId`, `BidderName`, `Amount`, `PayloadJson` (`jsonb`), `OccurredAtUtc`, `RecordedAtUtc`
- **`bid_history`**: `Id` (PK), `EventId` (Unique), `BidId`, `AuctionId`, `AuctionTitle`, `BidderId`, `BidderName`, `Amount`, `PreviousPrice`, `TotalBidsAfter`, `PlacedAtUtc`

Các service tự động chạy `MigrateAsync()` khi khởi động.

## 5. Mô tả gRPC (`bid_validation.proto`)

File proto dùng chung: `src/BuildingBlocks/Auction.Contracts/Protos/bid_validation.proto`

- **Service**: `bidvalidation.BidValidation`
- **RPC**: `rpc ValidateBid (ValidateBidRequest) returns (ValidateBidResponse)`
- **gRPC Server**: `BidValidation.Grpc` (HTTP/2 cleartext port `5001`, health port `5101`)
- **gRPC Client**: `Auction.Api` (`Grpc.Net.ClientFactory`)
- **Lưu ý tiền tệ**: Tất cả giá trị tiền được truyền dưới dạng chuỗi thập phân chuẩn `InvariantCulture` để tránh sai số dấu phẩy động (`double`/`float`).
- **Mã lỗi trả về**: `INVALID_AUCTION_ID`, `INVALID_BIDDER_ID`, `INVALID_BIDDER_NAME`, `INVALID_STARTING_PRICE`, `INVALID_CURRENT_PRICE`, `INVALID_MIN_INCREMENT`, `AUCTION_NOT_ACTIVE`, `AUCTION_NOT_STARTED`, `AUCTION_ENDED`, `INVALID_BID_AMOUNT`, `BID_AMOUNT_TOO_HIGH`, `ALREADY_HIGHEST_BIDDER`, `BID_TOO_LOW`.

## 6. RabbitMQ Exchange, Queue & Routing Key

| Thành phần | Tên | Loại / Mô tả |
|---|---|---|
| Main Exchange | `auction.events` | `topic` (durable) |
| Dead Letter Exchange | `auction.dlx` | `direct` (durable) |
| Hub Queue | `auction.hub.events` | Bind `bid.accepted`, `auction.created`, `auction.closed` |
| Audit Queue | `auction.audit.events` | Bind `#`, gắn DLX `auction.dlx` với routing key `audit.failed` |
| Audit DLQ | `auction.audit.dlq` | Lưu message lỗi không xử lý được để điều tra / replay |

### Routing Keys & Events
- `bid.accepted` → `BidAcceptedEvent` (chỉ phát khi lượt trả giá hợp lệ và đã commit DB)
- `auction.created` → `AuctionCreatedEvent`
- `auction.closed` → `AuctionClosedEvent`

## 7. Hướng dẫn kết nối SignalR

- **Endpoint**: `http://localhost:5002/hubs/auction`
- **Methods client gọi lên Hub**:
  - `JoinAuction(auctionId)` — Tham gia nhóm theo dõi phiên đấu giá
  - `LeaveAuction(auctionId)` — Rời nhóm
- **Events Hub phát về client**:
  - `BidAccepted` — Giá đấu mới hợp lệ cho phiên đang theo dõi
  - `AuctionUpdated` — Cập nhật tóm tắt giá ngoài danh sách (`lobby`)
  - `AuctionCreated` — Phiên đấu giá mới được tạo
  - `AuctionClosed` — Phiên kết thúc kèm thông tin người thắng
  - `ViewerCountUpdated` — Số lượng người đang xem phiên

## 8. Danh sách REST API

`Auction.Api` (`http://localhost:5000`) hỗ trợ đồng thời cả prefix chuẩn đề bài `/auctions` và `/api/auctions`:

| Method | Endpoint | Chức năng |
|---|---|---|
| `POST` | `/auctions` | Tạo phiên đấu giá mới (hỗ trợ `startTimeUtc` để lên lịch `Scheduled`) |
| `GET` | `/auctions?status=Active\|Scheduled\|Ended` | Lấy danh sách phiên đấu giá |
| `GET` | `/auctions/{id}` | Xem chi tiết phiên đấu giá + 50 lượt trả giá gần nhất |
| `POST` | `/auctions/{id}/bids` | Gửi lượt trả giá mới (gọi gRPC + `FOR UPDATE` + phát `bid.accepted`) |
| `GET` | `/auctions/{id}/bids` | Xem lịch sử trả giá của phiên |
| `POST` | `/auctions/{id}/close` | Chốt phiên sớm để xác định người thắng |
| `GET` | `/auctions/{id}/result` | Tra cứu kết quả / người thắng (`409` nếu phiên chưa kết thúc) |
| `GET` | `/users` | Danh sách người dùng |
| `POST` | `/users` | Tạo người dùng mới |
| `GET` | `/health` | Health check |

### `Audit.Worker` (`http://localhost:5003`)
| Method | Endpoint | Chức năng |
|---|---|---|
| `GET` | `/api/audit/logs?limit=50` | Xem audit log mới nhất |
| `GET` | `/api/audit/auctions/{auctionId}` | Xem `auditLogs` và `bidHistory` của phiên |
| `GET` | `/health` | Health check |

### Ví dụ Request / Response

**Tạo phiên đấu giá (`POST /auctions`)**
```json
{
  "title": "iPhone 17 Pro Max 512GB",
  "description": "Máy mới nguyên seal, bảo hành chính hãng.",
  "imageUrl": "📱",
  "startingPrice": 35000000,
  "minIncrement": 500000,
  "durationMinutes": 10
}
```

**Gửi lượt trả giá (`POST /auctions/{id}/bids`)**
```json
{
  "bidderId": "user-minh",
  "bidderName": "Minh Nguyễn",
  "amount": 35500000
}
```

**Response thành công (`201 Created`)**
```json
{
  "bid": {
    "id": "b1f...",
    "auctionId": "a2c...",
    "bidderId": "user-minh",
    "bidderName": "Minh Nguyễn",
    "amount": 35500000,
    "previousPrice": 35000000,
    "status": "Accepted",
    "placedAtUtc": "2026-12-29T15:15:00Z"
  },
  "auction": {
    "id": "a2c...",
    "title": "iPhone 17 Pro Max 512GB",
    "productName": "iPhone 17 Pro Max 512GB",
    "currentPrice": 35500000,
    "minimumNextBid": 36000000,
    "totalBids": 1,
    "status": "Active"
  }
}
```

**Response khi giá thấp (`409 Conflict` từ gRPC)**
```json
{
  "errorCode": "BID_TOO_LOW",
  "message": "Giá đấu quá thấp. Mức giá tối thiểu hợp lệ là 36,000,000.",
  "minimumRequiredBid": 36000000
}
```

## 9. Hướng dẫn chạy bằng Docker Compose

Yêu cầu: Docker Desktop / Docker Engine có `docker compose`.

```bash
docker compose up --build
```

Sau khi các container healthy:
- **Web Application**: http://localhost:8080
- **Auction API (OpenAPI JSON)**: http://localhost:5000/openapi/v1.json
- **Auction Hub (SignalR)**: http://localhost:5002/hubs/auction
- **Audit Worker API**: http://localhost:5003/api/audit/logs
- **RabbitMQ Management UI**: http://localhost:15672 (`guest` / `guest`)

> Mở `http://localhost:8080` ở 2 tab trình duyệt song song và đổi tên người dùng ở góc phải mỗi tab để trải nghiệm đặt giá realtime qua SignalR.

## 10. Hướng dẫn kiểm thử

```bash
dotnet test
```

Bộ kiểm thử trong `tests/BidValidation.Tests/` bao phủ:
1. Validate giá khởi điểm, giá tiếp theo, bước giá tối thiểu.
2. Từ chối giá thấp hơn/bằng giá hiện tại (`BID_TOO_LOW`).
3. Từ chối phiên chưa bắt đầu (`AUCTION_NOT_STARTED`) và đã kết thúc (`AUCTION_ENDED` / `AUCTION_NOT_ACTIVE`).
4. Giao tiếp **gRPC Client ↔ Server** thật qua HTTP/2 loopback (`GrpcBidValidationTests`).
5. Cấu trúc Exchange/Queue/Routing Key & JSON round-trip của `BidAcceptedEvent` (`MessagingAndRealtimeTests`).
6. Broadcast **SignalR** (`BidAccepted`, `AuctionUpdated`, `AuctionClosed`) và quản lý người xem đồng thời (`AuctionPresenceTracker`).
7. Xử lý cạnh tranh đồng thời nhiều lượt trả giá và xác định người thắng cuộc (`ConcurrencyAndWinnerTests`).
8. Tính idempotent của **Audit Worker** theo `EventId`.

## 11. Kế hoạch đẩy code lên GitHub từng phần / từng ngày

Xem chi tiết lộ trình 5 ngày và lệnh commit/push mẫu tại [docs/GITHUB_PUBLISH_PLAN.md](docs/GITHUB_PUBLISH_PLAN.md).
