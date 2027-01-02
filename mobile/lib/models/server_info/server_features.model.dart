import 'package:flutter/foundation.dart';
import 'package:freezed_annotation/freezed_annotation.dart';
import 'package:openapi/api.dart';

part 'server_features.model.freezed.dart';

/// Whether the server converts a video while it plays (Immich 3.0 and later, turned on by its administrator).
/// [unknown] when the server did not say, a server older than the function or a read that failed: never taken for
/// [off], which the server itself said
enum RealtimeTranscoding { on, off, unknown }

@freezed
abstract class ServerFeatures with _$ServerFeatures {
  const factory ServerFeatures({
    required bool trash,
    required bool map,
    required bool oauthEnabled,
    required bool passwordLogin,
    @Default(false) bool ocr,
    @Default(false) bool smartSearch,
    @Default(RealtimeTranscoding.unknown) RealtimeTranscoding realtimeTranscoding,
  }) = _ServerFeatures;

  /// [realtimeTranscoding] is read apart (ServerInfoService.getRealtimeTranscoding): [dto] says false too for a server
  /// that does not know the function (openapi_patching.dart)
  factory ServerFeatures.fromDto(
    ServerFeaturesDto dto, {
    RealtimeTranscoding realtimeTranscoding = RealtimeTranscoding.unknown,
  }) => ServerFeatures(
    trash: dto.trash,
    map: dto.map,
    oauthEnabled: dto.oauth,
    passwordLogin: dto.passwordLogin,
    ocr: dto.ocr,
    smartSearch: dto.smartSearch,
    realtimeTranscoding: realtimeTranscoding,
  );
}
