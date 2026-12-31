import 'dart:async';
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../alarm/alarm.dart';
import '../data/api_client.dart';
import '../data/channel_closing_api.dart';
import '../data/hotel_settings_api.dart';
import '../data/front_desk_store.dart';
import 'desk_action.dart';
import 'late_acks_screen.dart';

/// Quy tắc nhận khách đặt trên app, phút dọn phòng, số nhận tin dự phòng, số đo nhận đơn,
/// nút ẩn danh thông tin khách, khu vực, kênh không hoàn tiền và ngưỡng nhắc đóng kênh.
/// Mọi người xem được quy tắc; chỉ chủ và quản lý sửa được (máy chủ cũng chặn).
/// Khu vực, kênh không hoàn tiền chỉ chủ xem và sửa được.
/// Không ghi log ở đây: số điện thoại chỉ nằm trong ô nhập rồi gửi lên máy chủ.
class HotelSettingsScreen extends StatefulWidget {
  const HotelSettingsScreen({
    super.key,
    required this.api,
    required this.canManage,
    this.canAssignArea = false,
    this.canSetNonRefundable = false,
    this.channelApi,
    this.ring = playAlarm,
  });

  final HotelSettingsApi api;
  final bool canManage;

  /// `StaffPolicy.assignHotelArea`. Không có quyền thì không hiện, không gọi API.
  final bool canAssignArea;

  /// `StaffPolicy.manageNonRefundableChannels`. Không có quyền thì không hiện, không gọi API.
  final bool canSetNonRefundable;

  /// Ngưỡng đóng kênh: ai cũng xem, sửa theo [canManage]. `null` thì không hiện.
  final ChannelClosingApi? channelApi;

  /// Phát chuông một lần cho nút "Nghe thử chuông".
  final void Function() ring;

  @override
  State<HotelSettingsScreen> createState() => _HotelSettingsScreenState();
}

class _HotelSettingsScreenState extends State<HotelSettingsScreen> {
  BookingRules? _rules;
  AlertContactList? _contacts;
  String? _error;
  String? _contactsError;
  int? _cleaning;
  String? _cleaningError;
  GuestPrivacy? _privacy;
  String? _privacyError;
  AlertSettings? _alerts;
  String? _alertsError;
  AckStats? _ackStats;
  String? _ackStatsError;
  List<Area>? _areas;
  HotelArea? _area;
  String? _areaChoice;
  String? _areaError;
  List<NonRefundableChannel>? _nonRefundable;
  String? _nonRefundableError;
  List<ChannelThreshold>? _thresholds;
  String? _thresholdsError;
  final _thresholdInputs = <String, TextEditingController>{};
  bool _busy = false;

  /// Lần tải đang chạy của từng phần. Đang tải thì khoá nút sửa và nút Thử lại
  /// của phần đó; bấm Thử lại thêm thì dùng lại lần tải đang chạy.
  final _loads = <_Part, Future<bool>>{};

  bool _loading(_Part part) => _loads.containsKey(part);

  final _maxHours = TextEditingController();
  final _bookableDays = TextEditingController();
  final _lastStart = TextEditingController();
  final _cleaningMinutes = TextEditingController();
  final _dailyLimit = TextEditingController();

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _maxHours.dispose();
    _bookableDays.dispose();
    _lastStart.dispose();
    _cleaningMinutes.dispose();
    _dailyLimit.dispose();
    for (final input in _thresholdInputs.values) {
      input.dispose();
    }
    super.dispose();
  }

  static const _badData = 'Dữ liệu từ máy chủ không đúng. Thử lại sau.';

  Future<void> _load() async {
    await _loadRules();
    // Màn đã đóng trong lúc chờ thì thôi, không gọi tiếp máy chủ.
    if (mounted) await _loadCleaning();
    if (mounted) await _loadPrivacy();
    if (widget.canManage && mounted) await _loadContacts();
    if (widget.canManage && mounted) await _loadAlerts();
    if (widget.canManage && mounted) await _loadAckStats();
    if (widget.canAssignArea && mounted) await _loadArea();
    if (widget.canSetNonRefundable && mounted) await _loadNonRefundable();
    if (widget.channelApi != null && mounted) await _loadThresholds();
  }

  /// Chạy một lần tải của [part]; lỗi đã biết thì trả lời báo, không ném.
  /// Cờ đang tải luôn được tắt trong finally, kể cả khi gặp lỗi kiểu lạ.
  /// Lỗi cũ chỉ được xoá khi tải xong mà không lỗi.
  Future<bool> _fetch(
    _Part part,
    Future<void> Function() load,
    void Function(String? error) showError,
  ) {
    final running = _loads[part];
    if (running != null) return running;
    Future<bool> run() async {
      var finished = false;
      String? error;
      try {
        try {
          await load();
        } on ApiException catch (e) {
          error = e.message;
        } on TypeError {
          error = _badData;
        } on FormatException {
          error = _badData;
        }
        finished = true;
      } finally {
        _loads.remove(part);
        // Né lỗi dart2js (xem apps/README.md): closure chỉ bắt bản chép `final`.
        final done = finished;
        final message = error;
        if (mounted) {
          setState(() {
            if (done) showError(message);
          });
        }
      }
      return error == null;
    }

    // run() luôn dừng ở await đầu tiên nên finally chạy sau khi đã ghi vào map.
    final future = run();
    _loads[part] = future;
    if (mounted) setState(() {});
    return future;
  }

  /// Các hàm tải trả true khi tải được. Lỗi lúc đã có dữ liệu thì giữ dữ liệu
  /// cũ nhưng hiện dòng báo có thể cũ và khoá sửa phần đó tới khi tải lại được.
  Future<bool> _loadRules() => _fetch(
    _Part.rules,
    () async => _showRules(await widget.api.bookingRules()),
    (error) => _error = error,
  );

  Future<bool> _loadCleaning() => _fetch(
    _Part.cleaning,
    () async => _showCleaning(await widget.api.cleaningMinutes()),
    (error) => _cleaningError = error,
  );

  Future<bool> _loadPrivacy() => _fetch(_Part.privacy, () async {
    final privacy = await widget.api.guestPrivacy();
    if (mounted) setState(() => _privacy = privacy);
  }, (error) => _privacyError = error);

  /// Tắt ẩn danh là mở thông tin khách cho quầy nên hỏi lại trước.
  Future<void> _setAnonymous(bool anonymous) async {
    if (!anonymous) {
      final ok = await confirmAction(
        context,
        title: 'Tắt ẩn danh?',
        body:
            'Nhân viên khách sạn sẽ thấy họ tên khách thay vì chỉ mã đơn và biệt danh. '
            'Đơn đặt qua app Khách chỉ hiện họ tên khi quản trị app Khách cũng tắt ẩn danh.',
        action: 'Tắt ẩn danh',
      );
      if (!ok || !mounted) return;
    }
    await _run(() async {
      final next = await widget.api.updateGuestPrivacy(anonymous: anonymous);
      if (mounted) setState(() => _privacy = next);
    }, reload: _loadPrivacy);
  }

  void _showCleaning(int minutes) {
    if (!mounted) return;
    setState(() {
      _cleaning = minutes;
      _cleaningMinutes.text = '$minutes';
    });
  }

  Future<bool> _loadContacts() => _fetch(_Part.contacts, () async {
    final list = await widget.api.alertContacts();
    if (mounted) setState(() => _contacts = list);
  }, (error) => _contactsError = error);

  Future<bool> _loadAlerts() => _fetch(
    _Part.alerts,
    () async => _showAlerts(await widget.api.alertSettings()),
    (error) => _alertsError = error,
  );

  /// [keepDraft]: gạt công tắc thành công thì giữ hạn mức đang gõ dở. Mọi đường khác
  /// (lưu, tải lại sau lỗi) phải hiện đúng số của máy chủ.
  void _showAlerts(AlertSettings settings, {bool keepDraft = false}) {
    if (!mounted) return;
    setState(() {
      final untouched =
          _dailyLimit.text.trim() == (_alerts?.dailyLimit?.toString() ?? '');
      _alerts = settings;
      if (!keepDraft || untouched) {
        _dailyLimit.text = settings.dailyLimit?.toString() ?? '';
      }
    });
  }

  /// Các khoảng xem số đo nhận đơn, tính cả hôm nay (máy chủ nhận 1–30 ngày).
  static const ackStatsDayChoices = [7, 14, 30];
  int _ackStatsDays = ackStatsDayChoices.first;

  Future<bool> _loadAckStats() => _fetch(_Part.ackStats, () async {
    final stats = await widget.api.ackStats(days: _ackStatsDays);
    if (mounted) setState(() => _ackStats = stats);
  }, (error) => _ackStatsError = error);

  void _setAckStatsDays(int days) {
    if (days == _ackStatsDays) return;
    setState(() {
      _ackStatsDays = days;
      // Số của khoảng cũ không được đứng dưới tiêu đề khoảng mới.
      _ackStats = null;
      _ackStatsError = null;
    });
    unawaited(_loadAckStats());
  }

  /// Bật lên là tốn tiền tin nhắn nên hỏi lại trước.
  Future<void> _setAlertsEnabled(bool enabled) async {
    if (enabled) {
      final ok = await confirmAction(
        context,
        title: 'Bật báo lại bằng tin nhắn?',
        body:
            'Đơn chưa ai nhận sau 60 giây sẽ được nhắn tới các số nhận tin. '
            'Mỗi tin có tính phí, tối đa theo hạn mức mỗi ngày. '
            'Chỉ áp dụng cho đơn tới sau lúc bật.',
        action: 'Bật',
      );
      if (!ok || !mounted) return;
    }
    await _run(
      () async => _showAlerts(
        await widget.api.updateAlertEnabled(enabled: enabled),
        keepDraft: true,
      ),
      reload: _loadAlerts,
    );
  }

  /// Không báo "Đã lưu": máy chủ có thể đang giữ số khác số trên màn.
  void _nothingChanged() => ScaffoldMessenger.of(
    context,
  ).showSnackBar(const SnackBar(content: Text('Chưa đổi gì nên không gửi.')));

  Future<void> _saveDailyLimit() async {
    final text = _dailyLimit.text.trim();
    final limit = text.isEmpty ? null : int.tryParse(text);
    const b = alertDailyLimitBounds;
    if (text.isNotEmpty && (limit == null || limit < b.min || limit > b.max)) {
      await _fail('Hạn mức tin mỗi ngày từ ${b.min} đến ${b.max}');
      return;
    }
    // Không đổi thì không gửi, để không đè số người khác vừa sửa.
    if (limit == _alerts!.dailyLimit) return _nothingChanged();
    final ok = await _run(
      () async => _showAlerts(await widget.api.updateAlertDailyLimit(limit)),
      reload: _loadAlerts,
    );
    if (ok && mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Đã lưu hạn mức tin')));
    }
  }

  Future<bool> _loadArea() => _fetch(_Part.area, () async {
    final areas = await widget.api.areas();
    if (!mounted) return;
    final current = await widget.api.hotelArea();
    if (!mounted) return;
    setState(() => _areas = areas);
    _showArea(current);
  }, (error) => _areaError = error);

  void _showArea(HotelArea area) {
    if (!mounted) return;
    setState(() {
      _area = area;
      _areaChoice = area.areaId;
    });
  }

  Future<void> _saveArea() async {
    final choice = _areaChoice;
    if (choice == null) return;
    final ok = await _run(
      () async => _showArea(await widget.api.assignHotelArea(choice)),
      reload: _loadArea,
    );
    if (ok && mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Đã lưu khu vực')));
    }
  }

  /// Gỡ là khách sạn biến khỏi app Khách nên hỏi lại trước.
  Future<void> _removeArea() async {
    final ok = await confirmAction(
      context,
      title: 'Gỡ khu vực?',
      body: 'Khách sạn sẽ không còn hiện trên app Khách tới khi gán lại.',
      action: 'Gỡ',
    );
    if (!ok || !mounted) return;
    final removed = await _run(
      () async => _showArea(await widget.api.unassignHotelArea()),
      reload: _loadArea,
    );
    if (removed && mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Đã gỡ khu vực')));
    }
  }

  Future<bool> _loadNonRefundable() => _fetch(_Part.nonRefundable, () async {
    final channels = await widget.api.nonRefundableChannels();
    if (mounted) setState(() => _nonRefundable = channels);
  }, (error) => _nonRefundableError = error);

  Future<void> _setNonRefundable(String code, bool enabled) => _run(() async {
    final next = await widget.api.updateNonRefundableChannel(
      code,
      enabled: enabled,
    );
    if (!mounted) return;
    setState(
      () => _nonRefundable = [
        for (final c in _nonRefundable ?? const <NonRefundableChannel>[])
          c.code == next.code ? next : c,
      ],
    );
  }, reload: _loadNonRefundable);

  Future<bool> _loadThresholds() => _fetch(_Part.thresholds, () async {
    final list = await widget.channelApi!.thresholds();
    if (!mounted) return;
    setState(() {
      _thresholds = list;
      for (final t in list) {
        _showThreshold(t);
      }
    });
  }, (error) => _thresholdsError = error);

  void _showThreshold(ChannelThreshold t) =>
      (_thresholdInputs[t.channelCode] ??= TextEditingController()).text =
          t.threshold?.toString() ?? '';

  Future<void> _saveThreshold(String code) async {
    final text = _thresholdInputs[code]!.text.trim();
    final value = text.isEmpty ? null : int.tryParse(text);
    const b = channelThresholdBounds;
    if (text.isNotEmpty && (value == null || value < b.min || value > b.max)) {
      await _fail('Ngưỡng đóng kênh từ ${b.min} đến ${b.max}');
      return;
    }
    if (value ==
        _thresholds!.firstWhere((t) => t.channelCode == code).threshold) {
      return _nothingChanged();
    }
    // Chỉ thay dòng vừa lưu: ô của kênh khác đang nhập dở giữ nguyên.
    final ok = await _run(() async {
      final next = await widget.channelApi!.updateThreshold(code, value);
      if (!mounted) return;
      setState(() {
        _thresholds = [
          for (final t in _thresholds!)
            t.channelCode == next.channelCode ? next : t,
        ];
        _showThreshold(next);
      });
    }, reload: _loadThresholds);
    if (ok && mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Đã lưu ngưỡng')));
    }
  }

  void _showRules(BookingRules rules) {
    if (!mounted) return;
    setState(() {
      _rules = rules;
      _maxHours.text = '${rules.maxHours}';
      _bookableDays.text = '${rules.bookableDays}';
      _lastStart.text = '${rules.dayLastStartHour}';
    });
  }

  /// Chạy thao tác, báo lỗi bằng hộp thoại như các thao tác quầy.
  /// Thanh tiến trình chỉ chạy lúc chờ máy chủ, tắt trước khi hiện lỗi.
  /// Lỗi chưa rõ kết quả (mạng, dữ liệu trả về sai dạng) thì chạy [reload]
  /// trước rồi mới báo, lời báo nói đúng là đã tải lại được hay chưa.
  Future<bool> _run(
    Future<void> Function() action, {
    required Future<bool> Function() reload,
  }) async {
    String? failure;
    var outcomeUnknown = false;
    setState(() => _busy = true);
    // Tắt bận trong finally: lỗi kiểu lạ vẫn ném lên nhưng không kẹt bận.
    try {
      try {
        await action();
      } on ApiException catch (e) {
        failure = e.message;
        outcomeUnknown = e.outcomeUnknown;
      } on TypeError {
        // Máy chủ trả 2xx nhưng sai dạng: có thể đã lưu rồi.
        failure = _badData;
        outcomeUnknown = true;
      } on FormatException {
        failure = _badData;
        outcomeUnknown = true;
      }
      // Giữ bận (khoá nút, thanh tiến trình) cả lúc tải lại: chưa biết giá trị
      // thật thì chưa cho bấm lại.
      if (failure != null && outcomeUnknown && mounted) {
        final reloaded = await reload();
        failure += reloaded ? _unknownReloaded : _unknownNotReloaded;
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    if (failure == null) return true;
    if (mounted) await _fail(failure);
    return false;
  }

  static const _unknownReloaded =
      '\n\nChưa rõ máy chủ đã lưu chưa. Đã tải lại, giá trị đang hiện là '
      'của máy chủ: kiểm tra trước khi làm lại.';
  static const _unknownNotReloaded =
      '\n\nChưa rõ máy chủ đã lưu chưa, và tải lại cũng không được. Giá trị '
      'đang hiện có thể cũ: bấm Thử lại khi có mạng rồi kiểm tra.';

  /// Dòng báo khi tải lại lỗi mà vẫn còn dữ liệu cũ trên màn.
  Widget _staleNotice(
    String key,
    String error,
    _Part part,
    VoidCallback retry,
  ) => ListTile(
    key: ValueKey(key),
    contentPadding: EdgeInsets.zero,
    leading: const Icon(Icons.warning_amber),
    title: Text('$error\nGiá trị đang hiện có thể cũ.'),
    trailing: _retryButton(part, retry),
  );

  /// Nút Thử lại khoá trong lúc phần đó đang tải.
  Widget _retryButton(_Part part, VoidCallback retry) => TextButton(
    onPressed: _loading(part) ? null : retry,
    child: const Text('Thử lại'),
  );

  Future<void> _fail(String message) =>
      runDeskAction(context, () async => throw FrontDeskException(message));

  Future<void> _saveRules() async {
    final maxHours = int.tryParse(_maxHours.text.trim());
    final days = int.tryParse(_bookableDays.text.trim());
    final last = int.tryParse(_lastStart.text.trim());
    final l = bookingRuleLimits;
    String? problem;
    if (maxHours == null ||
        maxHours < l.maxHours.min ||
        maxHours > l.maxHours.max) {
      problem = 'Số giờ tối đa từ ${l.maxHours.min} đến ${l.maxHours.max}';
    } else if (days == null ||
        days < l.bookableDays.min ||
        days > l.bookableDays.max) {
      problem =
          'Số ngày đặt trước từ ${l.bookableDays.min} đến ${l.bookableDays.max}';
    } else if (last == null ||
        last < l.dayLastStartHour.min ||
        last > l.dayLastStartHour.max) {
      problem = 'Giờ vào trễ nhất từ 14 (14:00) đến 35 (11:00 sáng hôm sau)';
    }
    if (problem != null) {
      await _fail(problem);
      return;
    }
    // Chỉ gửi trường đã đổi, để không đè phần người khác vừa sửa.
    final rules = _rules!;
    int? changed(int value, int loaded) => value == loaded ? null : value;
    final newMaxHours = changed(maxHours!, rules.maxHours);
    final newDays = changed(days!, rules.bookableDays);
    final newLast = changed(last!, rules.dayLastStartHour);
    if (newMaxHours == null && newDays == null && newLast == null) {
      return _nothingChanged();
    }
    final ok = await _run(
      () async => _showRules(
        await widget.api.updateBookingRules(
          maxHours: newMaxHours,
          bookableDays: newDays,
          dayLastStartHour: newLast,
        ),
      ),
      reload: _loadRules,
    );
    if (ok && mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Đã lưu quy tắc')));
    }
  }

  Future<void> _saveCleaning() async {
    final minutes = int.tryParse(_cleaningMinutes.text.trim());
    const l = cleaningMinuteLimits;
    if (minutes == null || minutes < l.min || minutes > l.max) {
      await _fail('Phút dọn phòng từ ${l.min} đến ${l.max}');
      return;
    }
    if (minutes == _cleaning) return _nothingChanged();
    final ok = await _run(
      () async =>
          _showCleaning(await widget.api.updateCleaningMinutes(minutes)),
      reload: _loadCleaning,
    );
    if (ok && mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Đã lưu phút dọn phòng')));
    }
  }

  Future<void> _addContact() async {
    final input = await showDialog<({String label, String phone})>(
      context: context,
      builder: (context) => const _AddContactDialog(),
    );
    if (input == null || !mounted) return;
    final ok = await _run(
      () => widget.api.addAlertContact(label: input.label, phone: input.phone),
      reload: _loadContacts,
    );
    if (ok && mounted) await _loadContacts();
  }

  Future<void> _removeContact(AlertContact contact) async {
    final ok = await confirmAction(
      context,
      title: 'Xoá số nhận tin?',
      body:
          '${contact.label} (…${contact.last3}) sẽ không nhận tin báo đơn nữa.',
      action: 'Xoá',
    );
    if (!ok || !mounted) return;
    final removed = await _run(
      () => widget.api.removeAlertContact(contact.id),
      reload: _loadContacts,
    );
    if (removed && mounted) await _loadContacts();
  }

  /// Hiện giờ dạng 03:00 (hôm sau) cho dễ hiểu.
  static String describeHour(int hour) {
    final h = (hour % 24).toString().padLeft(2, '0');
    return hour >= 24 ? '$h:00 sáng hôm sau' : '$h:00';
  }

  Widget _number(
    String key,
    TextEditingController controller,
    String label,
    String help,
  ) => TextField(
    key: ValueKey(key),
    controller: controller,
    enabled: widget.canManage && !_busy,
    keyboardType: TextInputType.number,
    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
    decoration: InputDecoration(labelText: label, helperText: help),
    onChanged: (_) => setState(() {}),
  );

  /// Đã bấm nghe thử: hiện chỗ cần kiểm tra khi không nghe thấy.
  bool _rang = false;

  /// Mỗi lần bấm chỉ phát một hồi ngắn, không hẹn giờ lặp: chuông của đơn thật do
  /// màn chính tự gọi, nút này không đụng tới, và rời màn thì không còn gì phải tắt.
  void _testRing() {
    // Trình duyệt chỉ cho bật tiếng ngay trong lúc người dùng chạm.
    unlockAlarm();
    widget.ring();
    setState(() => _rang = true);
  }

  Widget _readySection() => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: 12,
    children: [
      Text(
        'Máy này đã sẵn sàng nhận đơn chưa',
        style: Theme.of(context).textTheme.titleMedium,
      ),
      const Text(
        'Nghe thử để chắc quầy nghe được chuông khi có đơn mới. '
        'Đang có đơn chờ thì chuông thật vẫn tự kêu, nút này không tắt.',
      ),
      if (!alarmReady && !_rang)
        const Text(
          'Trình duyệt chưa cho phát tiếng: bấm nút dưới để bật.',
          key: ValueKey('alarmBlocked'),
        ),
      FilledButton.tonalIcon(
        key: const ValueKey('testAlarm'),
        onPressed: _testRing,
        icon: const Icon(Icons.volume_up_outlined),
        label: const Text('Nghe thử chuông'),
      ),
      if (_rang)
        const Text(
          'Không nghe thấy? Tăng âm lượng, tắt chế độ im lặng và Không làm '
          'phiền, kiểm tra loa hoặc tai nghe rồi bấm lại.',
          key: ValueKey('alarmHelp'),
        ),
    ],
  );

  Widget _rulesSection(BookingRules rules) {
    final last = int.tryParse(_lastStart.text.trim());
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 12,
      children: [
        Text(
          'Quy tắc nhận khách đặt trên app',
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const Text('Đặt tại quầy không bị các giới hạn này.'),
        _number('maxHours', _maxHours, 'Theo giờ: tối đa (giờ)', '1 đến 24'),
        _number(
          'bookableDays',
          _bookableDays,
          'Đặt trước được (ngày, tính cả hôm nay)',
          '1 đến 30',
        ),
        _number(
          'dayLastStartHour',
          _lastStart,
          'Theo ngày: giờ vào trễ nhất',
          last != null && last >= 14 && last <= 35
              ? '${describeHour(last)} (14 đến 35, 27 là 03:00 hôm sau)'
              : '14 đến 35, 27 là 03:00 hôm sau',
        ),
        if (_error case final error?)
          _staleNotice('rulesStale', error, _Part.rules, _loadRules),
        if (widget.canManage)
          FilledButton(
            key: const ValueKey('saveRules'),
            onPressed: _busy || _error != null || _loading(_Part.rules)
                ? null
                : _saveRules,
            child: const Text('Lưu quy tắc'),
          )
        else
          const Text('Chỉ chủ hoặc quản lý sửa được.'),
      ],
    );
  }

  Widget _cleaningSection() {
    final title = Text(
      'Dọn phòng giữa hai khách',
      style: Theme.of(context).textTheme.titleMedium,
    );
    if (_cleaning == null) {
      final error = _cleaningError;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          title,
          if (error != null)
            ListTile(
              title: Text(error),
              trailing: _retryButton(_Part.cleaning, _loadCleaning),
            )
          else
            const Padding(
              padding: EdgeInsets.all(12),
              child: CircularProgressIndicator(),
            ),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 12,
      children: [
        title,
        const Text(
          'Phòng được tính là bận thêm chừng này phút sau giờ ra của mỗi khách. '
          'Chỉ áp dụng cho đơn thêm sau khi lưu; đơn đã có giữ số phút cũ.',
        ),
        _number(
          'cleaningMinutes',
          _cleaningMinutes,
          'Phút dọn phòng',
          '${cleaningMinuteLimits.min} đến ${cleaningMinuteLimits.max}',
        ),
        if (_cleaningError case final error?)
          _staleNotice('cleaningStale', error, _Part.cleaning, _loadCleaning),
        if (widget.canManage)
          FilledButton(
            key: const ValueKey('saveCleaning'),
            onPressed:
                _busy || _cleaningError != null || _loading(_Part.cleaning)
                ? null
                : _saveCleaning,
            child: const Text('Lưu phút dọn phòng'),
          )
        else
          const Text('Chỉ chủ hoặc quản lý sửa được.'),
      ],
    );
  }

  Widget _privacySection() {
    final privacy = _privacy;
    final title = Text(
      'Ẩn danh thông tin khách',
      style: Theme.of(context).textTheme.titleMedium,
    );
    if (privacy == null) {
      final error = _privacyError;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          title,
          if (error != null)
            ListTile(
              title: Text(error),
              trailing: _retryButton(_Part.privacy, _loadPrivacy),
            )
          else
            const Padding(
              padding: EdgeInsets.all(12),
              child: CircularProgressIndicator(),
            ),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        title,
        SwitchListTile(
          key: const ValueKey('guestAnonymous'),
          contentPadding: EdgeInsets.zero,
          title: const Text('Bật ẩn danh'),
          subtitle: Text(
            privacy.anonymous
                ? 'Đang bật: quầy chỉ thấy mã đơn, mã check-in và biệt danh.'
                : 'Đang tắt: quầy thấy họ tên khách.',
          ),
          value: privacy.anonymous,
          onChanged:
              widget.canManage &&
                  !_busy &&
                  _privacyError == null &&
                  !_loading(_Part.privacy)
              ? _setAnonymous
              : null,
        ),
        if (_privacyError case final error?)
          _staleNotice('privacyStale', error, _Part.privacy, _loadPrivacy),
        if (privacy.guestAppAnonymous)
          const ListTile(
            key: ValueKey('guestAppAnonymous'),
            contentPadding: EdgeInsets.zero,
            leading: Icon(Icons.lock_outline),
            title: Text(
              'Quản trị app Khách đang bật ẩn danh: đơn đặt qua app Khách luôn ẩn.',
            ),
          ),
        if (!widget.canManage) const Text('Chỉ chủ hoặc quản lý sửa được.'),
      ],
    );
  }

  Widget _contactsSection() {
    final list = _contacts;
    final error = _contactsError;
    final locked = _busy || error != null || _loading(_Part.contacts);
    final title = Text(
      'Số nhận tin khi đơn chưa ai nhận',
      style: Theme.of(context).textTheme.titleMedium,
    );
    if (list == null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          title,
          if (error != null)
            ListTile(
              title: Text(error),
              trailing: _retryButton(_Part.contacts, _loadContacts),
            )
          else
            const Padding(
              padding: EdgeInsets.all(12),
              child: CircularProgressIndicator(),
            ),
        ],
      );
    }
    final full = list.contacts.length >= list.maxContacts;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        title,
        Text('Tối đa ${list.maxContacts} số. Chỉ hiện 3 số cuối.'),
        for (final c in list.contacts)
          ListTile(
            key: ValueKey('contact-${c.id}'),
            leading: const Icon(Icons.sms),
            title: Text(c.label),
            subtitle: Text('…${c.last3}'),
            trailing: IconButton(
              tooltip: 'Xoá',
              onPressed: locked ? null : () => _removeContact(c),
              icon: const Icon(Icons.delete_outline),
            ),
          ),
        if (list.contacts.isEmpty)
          const ListTile(title: Text('Chưa có số nào.')),
        if (error != null)
          _staleNotice('contactsStale', error, _Part.contacts, _loadContacts),
        if (!list.encryptionAvailable)
          const ListTile(
            leading: Icon(Icons.lock_outline),
            title: Text('Máy chủ chưa sẵn sàng lưu số, chưa thêm được.'),
          ),
        Align(
          alignment: Alignment.centerLeft,
          child: OutlinedButton.icon(
            key: const ValueKey('addContact'),
            onPressed: locked || full || !list.encryptionAvailable
                ? null
                : _addContact,
            icon: const Icon(Icons.add),
            label: Text(full ? 'Đã đủ số' : 'Thêm số'),
          ),
        ),
      ],
    );
  }

  Widget _alertsSection() {
    final settings = _alerts;
    final error = _alertsError;
    final title = Text(
      'Báo lại bằng tin nhắn',
      style: Theme.of(context).textTheme.titleMedium,
    );
    if (settings == null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          title,
          if (error != null)
            ListTile(
              title: Text(error),
              trailing: _retryButton(_Part.alerts, _loadAlerts),
            )
          else
            const Padding(
              padding: EdgeInsets.all(12),
              child: CircularProgressIndicator(),
            ),
        ],
      );
    }
    final locked = _busy || error != null || _loading(_Part.alerts);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 12,
      children: [
        title,
        SwitchListTile(
          key: const ValueKey('alertsEnabled'),
          contentPadding: EdgeInsets.zero,
          title: const Text('Nhắn tin khi đơn chưa ai nhận sau 60 giây'),
          subtitle: Text(
            settings.enabled
                ? 'Đang bật. Hôm nay đã dùng ${settings.usedToday}/'
                      '${settings.effectiveDailyLimit} tin.'
                : 'Đang tắt: chỉ có chuông và thông báo trên app.',
          ),
          value: settings.enabled,
          onChanged: locked ? null : _setAlertsEnabled,
        ),
        if (settings.limitReached)
          const ListTile(
            key: ValueKey('alertsLimitReached'),
            contentPadding: EdgeInsets.zero,
            leading: Icon(Icons.sms_failed_outlined),
            title: Text(
              'Đã hết hạn mức hôm nay: tin nhắn dự phòng đang tắt, chuông vẫn reo.',
            ),
          ),
        if (!settings.providerConfigured)
          const ListTile(
            key: ValueKey('alertsNoProvider'),
            contentPadding: EdgeInsets.zero,
            leading: Icon(Icons.info_outline),
            title: Text(
              'Máy chủ chưa nối nhà cung cấp tin nhắn: bật lên cũng chưa gửi tin.',
            ),
          ),
        TextField(
          key: const ValueKey('alertDailyLimit'),
          controller: _dailyLimit,
          enabled: !locked,
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          decoration: InputDecoration(
            labelText: 'Hạn mức tin mỗi ngày',
            helperText:
                'Để trống: theo máy chủ (${settings.defaultDailyLimit} tin). '
                '${alertDailyLimitBounds.min} đến ${alertDailyLimitBounds.max}.',
          ),
        ),
        if (error != null)
          _staleNotice('alertsStale', error, _Part.alerts, _loadAlerts),
        FilledButton(
          key: const ValueKey('saveDailyLimit'),
          onPressed: locked ? null : _saveDailyLimit,
          child: const Text('Lưu hạn mức'),
        ),
      ],
    );
  }

  /// `2026-12-17` thành `17/12`.
  static String shortDay(String day) {
    final parts = day.split('-');
    return parts.length == 3 ? '${parts[2]}/${parts[1]}' : day;
  }

  static String ackRatio(AckStatsDay d) {
    final percent = d.inTimePercent;
    if (percent == null) return 'Chưa có đơn cần nhận';
    return '${d.acknowledgedInTime}/${d.orders} đơn ($percent%)';
  }

  static String describeAck(AckStatsDay d) => d.inTimePercent == null
      ? ackRatio(d)
      : 'Nhận trong 60 giây: ${ackRatio(d)}';

  /// Một tham số của số đo: rê chuột hoặc chạm vào tên để xem cách tính.
  Widget _ackParam(String id, String label, String help, String value) =>
      Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          children: [
            Expanded(
              child: Align(
                alignment: Alignment.centerLeft,
                child: Tooltip(
                  key: ValueKey('ackHelp-$id'),
                  message: help,
                  triggerMode: TooltipTriggerMode.tap,
                  showDuration: const Duration(seconds: 8),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Flexible(child: Text(label)),
                      const SizedBox(width: 6),
                      const Icon(Icons.help_outline, size: 16),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(width: 12),
            Flexible(child: Text(value, textAlign: TextAlign.end)),
          ],
        ),
      );

  /// Chỉ xem. Tỷ lệ thấp thì sửa chuông/thông báo trước, không tăng hạn mức tin
  /// (docs/thiet-ke-nhan-don.md mục 6).
  Widget _ackStatsSection() {
    final stats = _ackStats;
    final error = _ackStatsError;
    final heading = Tooltip(
      key: const ValueKey('ackStatsHelp'),
      message:
          'Tỷ lệ đơn được quầy bấm nhận trong 60 giây kể từ lúc đơn được '
          'xác nhận. Đơn huỷ hoặc hết hạn không tính.\n'
          'Nhận muộn: nhận sau 60 giây. Chưa ai nhận: quá 60 giây mà chưa '
          'ai bấm.\n'
          'Tin nhắn dự phòng: số tin đã tính vào hạn mức.',
      triggerMode: TooltipTriggerMode.tap,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: Text(
              'Nhận đơn $_ackStatsDays ngày qua',
              style: Theme.of(context).textTheme.titleMedium,
            ),
          ),
          const SizedBox(width: 6),
          const Icon(Icons.help_outline, size: 18),
        ],
      ),
    );
    final title = Row(
      spacing: 8,
      children: [
        Expanded(
          child: Align(
            alignment: AlignmentDirectional.centerStart,
            child: heading,
          ),
        ),
        DropdownButton<int>(
          key: const ValueKey('ackStatsDays'),
          value: _ackStatsDays,
          items: [
            for (final days in ackStatsDayChoices)
              DropdownMenuItem(value: days, child: Text('$days ngày')),
          ],
          // Khoá cả khi chưa tới lượt tải: menu đang mở mà bắt đầu tải thì lựa chọn bị bỏ qua.
          onChanged:
              _loading(_Part.ackStats) ||
                  (stats == null && _ackStatsError == null)
              ? null
              : (days) => _setAckStatsDays(days!),
        ),
      ],
    );
    if (stats == null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          title,
          if (error != null)
            ListTile(
              title: Text(error),
              trailing: _retryButton(_Part.ackStats, _loadAckStats),
            )
          else
            const Padding(
              padding: EdgeInsets.all(12),
              child: CircularProgressIndicator(),
            ),
        ],
      );
    }
    final t = stats.totals;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        title,
        Column(
          key: const ValueKey('ackStatsTotal'),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _ackParam(
              'inTime',
              'Nhận trong 60 giây',
              'Đơn quầy bấm nhận trong 60 giây kể từ lúc đơn được xác nhận, '
                  'trên tổng số đơn cần nhận. Đơn còn trong 60 giây đầu mà '
                  'chưa ai nhận thì chưa tính. Đơn huỷ hoặc hết hạn không tính.',
              ackRatio(t),
            ),
            _ackParam(
              'late',
              'Nhận muộn',
              'Đơn có người bấm nhận nhưng sau 60 giây. '
                  'Đơn huỷ hoặc hết hạn không tính.',
              '${t.acknowledgedLate} đơn',
            ),
            _ackParam(
              'notAck',
              'Chưa ai nhận',
              'Đơn đã quá 60 giây mà chưa ai bấm nhận. '
                  'Đơn huỷ hoặc hết hạn không tính.',
              '${t.notAcknowledged} đơn',
            ),
            _ackParam(
              'messages',
              'Tin nhắn dự phòng',
              'Số tin đã tính vào hạn mức, gồm cả tin đang gửi hoặc chưa rõ '
                  'kết quả. Tin bị nhà cung cấp từ chối không tính. Đơn sau đó '
                  'huỷ thì tin đã gửi vẫn tính.',
              '${t.messages} tin',
            ),
          ],
        ),
        Align(
          alignment: Alignment.centerRight,
          child: IconButton(
            key: const ValueKey('ackStatsReload'),
            tooltip: 'Tải lại',
            onPressed: _loading(_Part.ackStats) ? null : _loadAckStats,
            icon: const Icon(Icons.refresh),
          ),
        ),
        const Text(
          '60 giây tính từ lúc đơn được xác nhận; đơn còn trong 60 giây đầu '
          'chưa tính, đơn huỷ hoặc hết hạn không tính. Tỷ lệ thấp thì kiểm tra chuông '
          'và thông báo trên máy quầy trước, không nên tăng hạn mức tin.',
        ),
        for (final d in stats.daily.reversed)
          ListTile(
            key: ValueKey('ackStats-${d.day}'),
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: Text(shortDay(d.day)),
            title: Text(describeAck(d)),
            trailing: Text('${d.messages} tin'),
          ),
        if (error != null)
          _staleNotice('ackStatsStale', error, _Part.ackStats, _loadAckStats),
      ],
    );
  }

  Widget _areaSection() {
    final areas = _areas;
    final current = _area;
    final error = _areaError;
    final title = Text(
      'Khu vực',
      style: Theme.of(context).textTheme.titleMedium,
    );
    if (areas == null || current == null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          title,
          if (error != null)
            ListTile(
              title: Text(error),
              trailing: _retryButton(_Part.area, _loadArea),
            )
          else
            const Padding(
              padding: EdgeInsets.all(12),
              child: CircularProgressIndicator(),
            ),
        ],
      );
    }
    final locked = _busy || error != null || _loading(_Part.area);
    final currentId = current.areaId;
    // Khu vực đang gán có thể chưa có trong danh sách (vừa tạo): vẫn phải hiện.
    final names = {
      for (final a in areas) a.id: a.name,
      ?currentId: current.areaName ?? currentId,
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 12,
      children: [
        title,
        Text(
          currentId == null
              ? 'Chưa gán khu vực: khách sạn không hiện trên app Khách. '
                    'Nhập giá các hạng ở "Bảng giá phòng" trước khi gán: hạng '
                    'chưa có giá vẫn nhận đơn và khách thấy "Chưa có giá".'
              : 'Đang gán: ${names[currentId]}.',
          key: const ValueKey('currentArea'),
        ),
        if (names.isEmpty)
          const Text('Chưa có khu vực nào. Quản trị hệ thống tạo khu vực.')
        else
          DropdownButton<String>(
            key: const ValueKey('areaChoice'),
            isExpanded: true,
            hint: const Text('Chọn khu vực'),
            value: _areaChoice,
            items: [
              for (final MapEntry(:key, :value) in names.entries)
                DropdownMenuItem(value: key, child: Text(value)),
            ],
            onChanged: locked ? null : (id) => setState(() => _areaChoice = id),
          ),
        if (error != null)
          _staleNotice('areaStale', error, _Part.area, _loadArea),
        FilledButton(
          key: const ValueKey('saveArea'),
          onPressed: locked || _areaChoice == null || _areaChoice == currentId
              ? null
              : _saveArea,
          child: const Text('Lưu khu vực'),
        ),
        if (currentId != null)
          OutlinedButton(
            key: const ValueKey('removeArea'),
            onPressed: locked ? null : _removeArea,
            child: const Text('Gỡ khu vực'),
          ),
      ],
    );
  }

  Widget _nonRefundableSection() {
    final channels = _nonRefundable;
    final error = _nonRefundableError;
    final title = Text(
      'Kênh được đánh dấu "Không hoàn tiền"',
      style: Theme.of(context).textTheme.titleMedium,
    );
    if (channels == null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          title,
          if (error != null)
            ListTile(
              title: Text(error),
              trailing: _retryButton(_Part.nonRefundable, _loadNonRefundable),
            )
          else
            const Padding(
              padding: EdgeInsets.all(12),
              child: CircularProgressIndicator(),
            ),
        ],
      );
    }
    final locked = _busy || error != null || _loading(_Part.nonRefundable);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        title,
        const Text(
          'Tắt kênh thì quầy không đánh dấu thêm đơn của kênh đó; đơn đã đánh dấu '
          'giữ nguyên và vẫn bỏ đánh dấu được. Có ghi nhật ký.',
        ),
        for (final c in channels)
          SwitchListTile(
            key: ValueKey('nonRefundable-${c.code}'),
            contentPadding: EdgeInsets.zero,
            title: Text(c.name),
            subtitle: c.isActive
                ? null
                : const Text('Kênh đã ngừng nhận đơn mới'),
            value: c.enabled,
            onChanged: locked ? null : (on) => _setNonRefundable(c.code, on),
          ),
        if (error != null)
          _staleNotice(
            'nonRefundableStale',
            error,
            _Part.nonRefundable,
            _loadNonRefundable,
          ),
      ],
    );
  }

  Widget _thresholdsSection() {
    final list = _thresholds;
    final error = _thresholdsError;
    final title = Text(
      'Ngưỡng đóng kênh',
      style: Theme.of(context).textTheme.titleMedium,
    );
    if (list == null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          title,
          if (error != null)
            ListTile(
              title: Text(error),
              trailing: _retryButton(_Part.thresholds, _loadThresholds),
            )
          else
            const Padding(
              padding: EdgeInsets.all(12),
              child: CircularProgressIndicator(),
            ),
        ],
      );
    }
    final locked = _busy || error != null || _loading(_Part.thresholds);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 12,
      children: [
        title,
        const Text(
          'Hạng phòng còn từ chừng này phòng trở xuống thì app nhắc quầy đóng '
          'kênh. Để trống: không nhắc. App không tự đóng kênh, quầy phải đóng '
          'trên trang của kênh.',
        ),
        if (list.isEmpty) const Text('Chưa có kênh nào.'),
        for (final t in list)
          Row(
            spacing: 8,
            children: [
              Expanded(
                child: TextField(
                  key: ValueKey('threshold-${t.channelCode}'),
                  controller: _thresholdInputs[t.channelCode],
                  enabled: widget.canManage && !locked,
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  decoration: InputDecoration(
                    labelText: '${t.channelName}: còn từ X phòng trở xuống',
                    hintText: 'Không nhắc',
                  ),
                ),
              ),
              if (widget.canManage)
                OutlinedButton(
                  key: ValueKey('saveThreshold-${t.channelCode}'),
                  onPressed: locked
                      ? null
                      : () => _saveThreshold(t.channelCode),
                  child: const Text('Lưu'),
                ),
            ],
          ),
        if (error != null)
          _staleNotice(
            'thresholdsStale',
            error,
            _Part.thresholds,
            _loadThresholds,
          ),
        if (!widget.canManage) const Text('Chỉ chủ hoặc quản lý sửa được.'),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => PopScope(
    // Đang gửi thì không cho đóng, để lỗi (nếu có) còn chỗ hiện.
    canPop: !_busy,
    child: _screen(context),
  );

  Widget _screen(BuildContext context) {
    final rules = _rules;
    final Widget body;
    PreferredSizeWidget? index;
    if (rules == null) {
      body = Center(
        child: _error == null
            ? const CircularProgressIndicator()
            : Column(
                mainAxisSize: MainAxisSize.min,
                spacing: 12,
                children: [
                  Text(_error!, textAlign: TextAlign.center),
                  FilledButton(
                    onPressed: _loading(_Part.rules) ? null : _load,
                    child: const Text('Thử lại'),
                  ),
                ],
              ),
      );
    } else {
      final sections = _sections(rules);
      final content = SingleChildScrollView(
        key: const ValueKey('settingsContent'),
        padding: const EdgeInsets.all(16),
        // Dựng đủ mọi phần (không quá 10) để mục lục nhảy tới được phần chưa cuộn đến.
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final (i, s) in sections.indexed) ...[
              if (i > 0) const Divider(height: 32),
              KeyedSubtree(key: _anchors[s.id] ??= GlobalKey(), child: s.child),
            ],
          ],
        ),
      );
      if (MediaQuery.sizeOf(context).width >= _sideIndexWidth) {
        body = Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              width: 220,
              child: SingleChildScrollView(
                key: const ValueKey('settingsIndex'),
                padding: const EdgeInsets.all(8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final s in sections)
                      TextButton(
                        key: ValueKey('goto-${s.id}'),
                        style: TextButton.styleFrom(
                          alignment: Alignment.centerLeft,
                          minimumSize: const Size.fromHeight(48),
                        ),
                        onPressed: () => _goTo(s.id),
                        child: Text(s.label),
                      ),
                  ],
                ),
              ),
            ),
            const VerticalDivider(width: 1),
            Expanded(child: content),
          ],
        );
      } else {
        body = content;
        index = _chipIndex(context, sections);
      }
    }
    return Scaffold(
      appBar: AppBar(title: const Text('Cài đặt khách sạn'), bottom: index),
      body: Column(
        children: [
          if (_busy) const LinearProgressIndicator(),
          Expanded(child: body),
        ],
      ),
    );
  }

  /// Từ bề rộng này mục lục đứng thành cột bên trái, hẹp hơn thì là hàng chip.
  static const _sideIndexWidth = 1000.0;

  final _anchors = <String, GlobalKey>{};

  /// Các phần vai trò này được xem. Mục lục và thân màn cùng lấy từ đây nên luôn khớp.
  List<({String id, String label, Widget child})> _sections(
    BookingRules rules,
  ) => [
    (id: 'ready', label: 'Máy này', child: _readySection()),
    (id: 'rules', label: 'Quy tắc đặt', child: _rulesSection(rules)),
    (id: 'cleaning', label: 'Dọn phòng', child: _cleaningSection()),
    if (widget.canManage) ...[
      (id: 'contacts', label: 'Số nhận tin', child: _contactsSection()),
      (id: 'alerts', label: 'Tin nhắn báo lại', child: _alertsSection()),
      (
        id: 'ackStats',
        label: 'Số đo nhận đơn',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _ackStatsSection(),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                key: const ValueKey('openLateAcks'),
                icon: const Icon(Icons.timer_outlined),
                label: const Text('Đơn nhận trễ theo lễ tân'),
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => LateAcksScreen(api: widget.api),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    ],
    (id: 'privacy', label: 'Ẩn danh', child: _privacySection()),
    if (widget.canAssignArea)
      (id: 'area', label: 'Gán khu vực', child: _areaSection()),
    if (widget.canSetNonRefundable)
      (
        id: 'nonRefundable',
        label: 'Không hoàn tiền',
        child: _nonRefundableSection(),
      ),
    if (widget.channelApi != null)
      (id: 'thresholds', label: 'Đóng kênh', child: _thresholdsSection()),
  ];

  void _goTo(String id) {
    final target = _anchors[id]?.currentContext;
    if (target == null) return;
    unawaited(
      Scrollable.ensureVisible(
        target,
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 250),
        curve: Curves.easeOutCubic,
      ),
    );
  }

  /// Hàng chip nằm trong thanh trên nên không trôi theo nội dung.
  PreferredSizeWidget _chipIndex(
    BuildContext context,
    List<({String id, String label, Widget child})> sections,
  ) => PreferredSize(
    // Chữ phóng to thì chip cao lên theo.
    preferredSize: Size.fromHeight(
      36 + MediaQuery.textScalerOf(context).scale(20),
    ),
    child: ScrollConfiguration(
      // Mặc định chuột không kéo ngang được trên web, máy tính.
      behavior: ScrollConfiguration.of(
        context,
      ).copyWith(dragDevices: {...PointerDeviceKind.values}, scrollbars: false),
      child: SingleChildScrollView(
        key: const ValueKey('settingsIndex'),
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Row(
          spacing: 8,
          children: [
            for (final s in sections)
              ActionChip(
                key: ValueKey('goto-${s.id}'),
                label: Text(s.label),
                onPressed: () => _goTo(s.id),
              ),
          ],
        ),
      ),
    ),
  );
}

enum _Part {
  rules,
  cleaning,
  privacy,
  contacts,
  alerts,
  ackStats,
  area,
  nonRefundable,
  thresholds,
}

class _AddContactDialog extends StatefulWidget {
  const _AddContactDialog();

  @override
  State<_AddContactDialog> createState() => _AddContactDialogState();
}

class _AddContactDialogState extends State<_AddContactDialog> {
  final _label = TextEditingController();
  final _phone = TextEditingController();

  @override
  void dispose() {
    _label.dispose();
    _phone.dispose();
    super.dispose();
  }

  /// Cùng quy tắc với máy chủ (`alert-contact.schemas.ts`): báo ngay trong hộp, không
  /// để gửi rồi mất chữ đã nhập.
  static final _separators = RegExp(r'[\s.\-()]');
  static final _mobile = RegExp(r'^(?:0|\+?84)[35789][0-9]{8}$');

  /// Đã bấm Thêm với số sai dạng: từ đó báo theo từng lần gõ.
  bool _checked = false;

  bool get _ready =>
      _label.text.trim().isNotEmpty && _phone.text.trim().isNotEmpty;

  bool get _phoneOk =>
      _mobile.hasMatch(_phone.text.replaceAll(_separators, ''));

  void _submit() {
    if (!_phoneOk) {
      setState(() => _checked = true);
      return;
    }
    Navigator.pop(context, (
      label: _label.text.trim(),
      phone: _phone.text.trim(),
    ));
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: const Text('Thêm số nhận tin'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        TextField(
          key: const ValueKey('contactLabel'),
          controller: _label,
          maxLength: 50,
          decoration: const InputDecoration(
            labelText: 'Tên gợi nhớ (vd: Quầy, Quản lý)',
            helperText: 'Không ghi số điện thoại vào đây',
          ),
          onChanged: (_) => setState(() {}),
        ),
        TextField(
          key: const ValueKey('contactPhone'),
          controller: _phone,
          // Số kèm dấu ngăn vẫn ngắn hơn; máy chủ nhận tối đa 32.
          inputFormatters: [LengthLimitingTextInputFormatter(32)],
          keyboardType: TextInputType.phone,
          autofillHints: const [],
          decoration: InputDecoration(
            labelText: 'Số di động',
            errorText: _checked && !_phoneOk
                ? 'Số di động Việt Nam không hợp lệ'
                : null,
          ),
          onChanged: (_) => setState(() {}),
        ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Huỷ'),
      ),
      FilledButton(
        key: const ValueKey('contactSubmit'),
        onPressed: _ready ? _submit : null,
        child: const Text('Thêm'),
      ),
    ],
  );
}
