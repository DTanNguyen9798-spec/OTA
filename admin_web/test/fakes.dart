import 'dart:async';

import 'package:admin_web/data/admin_api.dart';
import 'package:admin_web/data/api_client.dart';
import 'package:admin_web/data/session.dart';

class MemoryStorage implements SessionStorage {
  MemoryStorage([this.value]);

  String? value;

  @override
  Future<String?> read() async => value;

  @override
  Future<void> write(String value) async => this.value = value;

  @override
  Future<void> delete() async => value = null;
}

/// Máy chủ quản trị giả, giữ trạng thái trong bộ nhớ.
class FakeAdminApi implements AdminApi {
  bool anonymous = true;
  final areaList = <Area>[];
  final channelList = <Channel>[];
  final calls = <String>[];

  /// Lỗi ném ở lần gọi kế tiếp (rồi tự xoá).
  ApiException? failNext;

  /// Ghi thật rồi mới ném lỗi (mất mạng lúc chờ phản hồi).
  bool failAfterWrite = false;

  /// Giữ lần gọi ghi tới khi hoàn thành.
  Completer<void>? hold;

  Future<void> _maybeFail({bool write = false}) async {
    if (hold != null) await hold!.future;
    final error = failNext;
    if (error != null && !(write && failAfterWrite)) {
      failNext = null;
      throw error;
    }
  }

  void _afterWrite() {
    final error = failNext;
    if (error != null && failAfterWrite) {
      failNext = null;
      failAfterWrite = false;
      throw error;
    }
  }

  @override
  Future<bool> guestAppAnonymous() async {
    calls.add('get privacy');
    await _maybeFail();
    return anonymous;
  }

  @override
  Future<bool> setGuestAppAnonymous(bool anonymous) async {
    calls.add('set privacy $anonymous');
    await _maybeFail(write: true);
    this.anonymous = anonymous;
    _afterWrite();
    return anonymous;
  }

  @override
  Future<List<Area>> areas() async {
    calls.add('list areas');
    await _maybeFail();
    return [...areaList]..sort(
      (a, b) => a.sortOrder != b.sortOrder
          ? a.sortOrder - b.sortOrder
          : a.name.compareTo(b.name),
    );
  }

  @override
  Future<Area> createArea({
    required String name,
    required int sortOrder,
  }) async {
    calls.add('create $name $sortOrder');
    await _maybeFail(write: true);
    final area = Area(
      id: 'a${areaList.length + 1}',
      name: name,
      sortOrder: sortOrder,
    );
    areaList.add(area);
    _afterWrite();
    return area;
  }

  @override
  Future<Area> updateArea(String id, {String? name, int? sortOrder}) async {
    calls.add('update $id ${name ?? '-'} ${sortOrder ?? '-'}');
    await _maybeFail(write: true);
    final i = areaList.indexWhere((a) => a.id == id);
    final old = areaList[i];
    final area = Area(
      id: id,
      name: name ?? old.name,
      sortOrder: sortOrder ?? old.sortOrder,
    );
    areaList[i] = area;
    _afterWrite();
    return area;
  }

  @override
  Future<List<Channel>> channels() async {
    calls.add('list channels');
    await _maybeFail();
    return [...channelList]..sort(
      (a, b) => a.isActive != b.isActive
          ? (a.isActive ? -1 : 1)
          : a.name.toLowerCase().compareTo(b.name.toLowerCase()),
    );
  }

  @override
  Future<Channel> createChannel({
    required String code,
    required String name,
    required bool hasExternalCode,
  }) async {
    calls.add('create channel $code $name $hasExternalCode');
    await _maybeFail(write: true);
    final channel = Channel(
      code: code,
      name: name,
      hasExternalCode: hasExternalCode,
      isActive: true,
      system: false,
    );
    channelList.add(channel);
    _afterWrite();
    return channel;
  }

  @override
  Future<Channel> updateChannel(
    String code, {
    String? name,
    bool? isActive,
  }) async {
    calls.add('update channel $code ${name ?? '-'} ${isActive ?? '-'}');
    await _maybeFail(write: true);
    final i = channelList.indexWhere((c) => c.code == code);
    final old = channelList[i];
    final channel = Channel(
      code: code,
      name: name ?? old.name,
      hasExternalCode: old.hasExternalCode,
      isActive: isActive ?? old.isActive,
      system: old.system,
    );
    channelList[i] = channel;
    _afterWrite();
    return channel;
  }
}
