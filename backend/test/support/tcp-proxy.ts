import { AddressInfo, connect, createServer, Socket } from 'node:net';

export interface TcpProxy {
  /** Chuỗi kết nối đi qua proxy. */
  url: string;
  /** Đứt ngầm: mọi kết nối còn mở nhưng không byte nào qua được, không có FIN hay RST. */
  cut(): void;
  /** Mạng có lại: kết nối mới đi được, kết nối cũ chết luôn như khi NAT đã quên chúng. */
  restore(): void;
  close(): Promise<void>;
}

/** Đặt giữa app và PostgreSQL để giả lập mạng đứt mà hai đầu không hay biết. */
export async function createTcpProxy(databaseUrl: string): Promise<TcpProxy> {
  const target = new URL(databaseUrl);
  const sockets = new Set<Socket>();
  // Kết nối còn thông. Đứt thì bị lấy ra khỏi đây và không bao giờ thông lại.
  const live = new Set<Socket>();
  let down = false;

  const server = createServer({ allowHalfOpen: true }, (client) => {
    const upstream = connect({
      host: target.hostname,
      port: Number(target.port || 5432),
      allowHalfOpen: true,
    });
    for (const [from, to] of [
      [client, upstream],
      [upstream, client],
    ]) {
      sockets.add(from);
      if (!down) live.add(from);
      from.on('data', (chunk) => {
        if (live.has(from)) to.write(chunk);
      });
      // Đầu kia chỉ biết kết nối đóng khi đường truyền còn thông.
      from.on('end', () => {
        if (live.has(from)) to.end();
      });
      from.on('close', () => {
        if (live.has(from)) to.destroy();
        sockets.delete(from);
        live.delete(from);
      });
      from.on('error', () => {});
    }
  });
  await new Promise<void>((resolve) =>
    server.listen(0, '127.0.0.1', () => resolve()),
  );

  const url = new URL(databaseUrl);
  url.hostname = '127.0.0.1';
  url.port = String((server.address() as AddressInfo).port);
  return {
    url: url.toString(),
    cut() {
      down = true;
      live.clear();
    },
    restore() {
      down = false;
    },
    async close() {
      const closed = new Promise((resolve) => server.close(resolve));
      for (const socket of sockets) socket.destroy();
      await closed;
    },
  };
}
