import 'dart:async';

import 'package:flutter/foundation.dart';

import 'api_client.dart';
import 'room_sales_api.dart';

/// Khoá tạm và số phòng mở bán, dùng chung cho lời nhắc ở màn chính và màn
/// "Bán trên app".
class RoomSalesStore extends ChangeNotifier {
  RoomSalesStore(this.api);

  final RoomSalesApi api;

  List<RoomLock>? _locks;
  SaleCaps? _caps;
  String? _error;
  bool _busy = false;
  bool _stale = false;
  bool _disposed = false;

  /// Lần tải mới nhất; phản hồi của lần cũ hơn, hoặc gửi trước lúc ghi, bị bỏ.
  int _sequence = 0;
  int _applied = 0;

  static const _badData = 'Dữ liệu từ máy chủ không đúng. Thử lại sau.';

  /// `null` là chưa tải được lần nào.
  List<RoomLock>? get locks => _locks;
  SaleCaps? get caps => _caps;

  /// Lỗi của lần tải gần nhất; dữ liệu cũ vẫn giữ.
  String? get error => _error;

  /// Đang gửi một thao tác.
  bool get busy => _busy;

  /// Dữ liệu có thể đã cũ (tải lại lỗi, hoặc ghi chưa rõ kết quả): khoá thao tác
  /// cho tới khi tải lại được.
  bool get stale => _stale;

  bool get canWrite => !_busy && !_stale;

  /// Còn hạng chưa nhập số phòng mở bán hôm nay.
  bool get needsEntry => _caps?.types.any((t) => !t.enteredToday) ?? false;

  Future<void> load() async {
    if (_disposed) return;
    final sequence = ++_sequence;
    List<RoomLock>? locks;
    SaleCaps? caps;
    String? error;
    try {
      (locks, caps) = await (api.roomLocks(), api.saleCaps()).wait;
    } on ParallelWaitError catch (e) {
      final (first, second) = e.errors as (AsyncError?, AsyncError?);
      final cause = (first ?? second)?.error;
      error = cause is ApiException ? cause.message : _badData;
    }
    // Bỏ phản hồi cũ; không bỏ chỉ vì đã có lần sau đang chạy.
    if (_disposed || sequence < _applied) return;
    _applied = sequence;
    if (error == null) {
      _locks = locks;
      _caps = caps;
      _error = null;
      _stale = false;
    } else {
      _error = error;
      _stale = _locks != null;
    }
    notifyListeners();
  }

  /// Gửi một thao tác rồi tải lại. Lỗi ném [ApiException]; chưa rõ máy chủ đã ghi
  /// chưa thì đánh dấu dữ liệu cũ, người gọi báo rồi gọi [load].
  Future<void> write(Future<void> Function(RoomSalesApi api) action) async {
    if (!canWrite) return;
    _busy = true;
    notifyListeners();
    try {
      await action(api);
      // Bỏ mọi phản hồi tải gửi trước lúc ghi.
      _applied = ++_sequence;
      await load();
    } on ApiException catch (e) {
      if (e.outcomeUnknown) {
        _applied = ++_sequence;
        _stale = true;
      }
      rethrow;
    } finally {
      _busy = false;
      notifyListeners();
    }
  }

  @override
  void notifyListeners() {
    if (!_disposed) super.notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
