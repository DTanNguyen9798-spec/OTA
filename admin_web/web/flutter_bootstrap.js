{{flutter_js}}
{{flutter_build_config}}

// Lấy CanvasKit ngay trên máy chủ của app, không qua CDN của Google:
// mạng tới Google chậm thì quầy lễ tân vẫn mở được app.
_flutter.loader.load({ config: { canvasKitBaseUrl: "canvaskit/" } });
