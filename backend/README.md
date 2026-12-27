# Backend OTA

## Description

Backend của OTA (NestJS, TypeScript): API đặt phòng cho nhân viên và app Khách, đăng nhập và phân quyền nhân viên, kênh WebSocket báo đơn cho quầy. Nghiệp vụ và danh sách API: `docs/nghiep-vu-khach-san.md`.

## Project setup

```bash
$ npm install
```

Cần PostgreSQL đang chạy (xem `README.md` ở thư mục gốc) và file `.env` chép từ `.env.example`.

```bash
$ npm run db:migrate
$ npm run db:seed
# tạo khách sạn mới (chưa có tài khoản, phòng, giá); mã đã có thì báo lỗi
# các bước tiếp theo tới lúc mở bán: docs/huong-dan-mo-khach-san-moi.md
$ npm run hotel:create <mã khách sạn> "<tên>"
# tạo chủ khách sạn đầu tiên, hoặc đặt lại khi quên mật khẩu
$ npm run staff:owner <mã khách sạn> <mã nhân viên> "<tên>"
# cấp quyền quản trị toàn hệ thống (in token 12 giờ), hoặc thu hồi
$ npm run platform:admin grant <mã> "<tên>"
$ npm run platform:admin revoke <mã>
```

## Compile and run the project

```bash
# development
$ npm run start

# watch mode
$ npm run start:dev

# production mode (chạy bản đã build)
$ npm run build
$ npm run start:prod
```

`start:prod` không tự đọc `.env`: khai biến trong môi trường máy chủ, hoặc chạy `node --env-file=.env dist/main`.

## Run tests

```bash
# unit tests
$ npm run test

# e2e tests
$ npm run test:e2e

# test coverage
$ npm run test:cov
```

## Observability

In production applications, observability is essential for understanding how your system behaves, detecting issues early, and maintaining reliable performance.

[NestJS Observe](https://observe.nestjs.com) automatically instruments your NestJS application, giving you deep visibility into your system with minimal setup:

- **Distributed tracing:** Follow requests across services and understand how they flow through your system.
- **Waterfall analysis:** Visualize request execution and identify slow operations, bottlenecks, and unexpected delays.
- **Performance analysis:** Analyze application performance in real time and quickly pinpoint areas that need optimization.
- **Metrics:** Track key application and infrastructure metrics to understand system health and performance trends.
- **Logging:** Centralize and correlate logs with traces and other telemetry to make debugging easier.
- **Error tracking:** Detect errors quickly and investigate their root causes with the surrounding context.
- **SLA monitoring:** Track service-level objectives and identify when your application is approaching or exceeding defined thresholds.
- **Alarms and alerts:** Set up alerts for critical errors, performance degradation, SLA violations, and other anomalies so your team can react quickly.

This project is already instrumented. To connect it, run this and approve the code it prints at [observe.nestjs.com/link](https://observe.nestjs.com/link) - signing up for free if you have no account:

```bash
$ npx @nestjs/observe link
```

It writes the app key and secret into `.env` and makes every `nest start` script (`start`, `start:dev`, `start:debug`) load it. In production, set `OBSERVE_APP_KEY` and `OBSERVE_APP_SECRET` in the environment instead.

Or do it by hand: create an application and an API key at [observe.nestjs.com](https://observe.nestjs.com), and set the pair as `OBSERVE_APP_KEY` and `OBSERVE_APP_SECRET` in the environment the app runs in.

The free plan needs no payment details and covers 300,000 events a month. You can also browse the [live demo](https://www.observe-demo.nestjs.com/dashboard) first - the whole dashboard over a busy service's data, with nothing to install.
