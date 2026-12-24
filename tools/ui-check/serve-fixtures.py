# 截图检查用的「网络目录」测试数据：目录索引 + 一个故意下得很慢的 PDF。
# android-screens.sh 在运行机器上启动它（python3 serve-fixtures.py <目录> <端口>），
# 模拟器里通过 http://10.0.2.2:<端口>/ 访问。只服务测试占位内容，不含任何教材。
import http.server
import os
import sys
import time

directory = os.path.abspath(sys.argv[1])
port = int(sys.argv[2]) if len(sys.argv) > 2 else 8765

# 慢速 PDF 的大小和速度：80 MB、每 20 毫秒 64 KB（约 3 MB/s，半分钟下完），够截「下载中」、通知栏进度和回到 App 后的进度
SLOW_BYTES = 80 * 1024 * 1024
CHUNK = 64 * 1024
CHUNK_DELAY = 0.02


class Handler(http.server.SimpleHTTPRequestHandler):
    def __init__(self, *args, **kwargs):
        super().__init__(*args, directory=directory, **kwargs)

    def log_message(self, fmt, *args):
        sys.stderr.write("[fixtures] %s\n" % (fmt % args))

    def do_GET(self):
        if not self.path.startswith("/slow/"):
            super().do_GET()
            return
        self.send_response(200)
        self.send_header("Content-Type", "application/pdf")
        self.send_header("Content-Length", str(SLOW_BYTES))
        self.end_headers()
        # 只是一个以 %PDF 开头的占位文件，不是真的教材
        block = b"%PDF-1.4\n" + (b"%" * (CHUNK - 9))
        sent = 0
        try:
            while sent < SLOW_BYTES:
                n = min(CHUNK, SLOW_BYTES - sent)
                self.wfile.write(block[:n])
                sent += n
                time.sleep(CHUNK_DELAY)
        except (BrokenPipeError, ConnectionResetError):
            sys.stderr.write("[fixtures] slow download interrupted at %d bytes\n" % sent)


if __name__ == "__main__":
    server = http.server.ThreadingHTTPServer(("127.0.0.1", port), Handler)
    print("[fixtures] serving %s on 127.0.0.1:%d" % (directory, port), flush=True)
    server.serve_forever()
