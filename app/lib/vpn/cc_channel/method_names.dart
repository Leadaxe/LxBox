part of '../cc_channel.dart';

// -----------------------------------------------------------------------------
// Method-name константы — имена нативных методов `MethodChannel`, которые
// вызывает [CcChannel]. Строки те же, что были литералами в вызовах.
// -----------------------------------------------------------------------------

class _CcMethods {
  const _CcMethods._();

  static const ccCancelOpenConnectChallenge = 'ccCancelOpenConnectChallenge';
  static const ccCancelPing = 'ccCancelPing';
  static const ccClearDnsCache = 'ccClearDnsCache';
  static const ccCloseConnection = 'ccCloseConnection';
  static const ccCloseConnections = 'ccCloseConnections';
  static const ccConnectProfiler = 'ccConnectProfiler';
  static const ccConnectScreen = 'ccConnectScreen';
  static const ccConnectScreenDns = 'ccConnectScreenDns';
  static const ccDisconnectProfiler = 'ccDisconnectProfiler';
  static const ccDisconnectScreen = 'ccDisconnectScreen';
  static const ccDisconnectScreenDns = 'ccDisconnectScreenDns';
  static const ccGetDnsGroups = 'ccGetDnsGroups';
  static const ccGetGroups = 'ccGetGroups';
  static const ccGetGroup = 'ccGetGroup';
  static const ccGetOpenConnectStatus = 'ccGetOpenConnectStatus';
  static const ccGetOutbounds = 'ccGetOutbounds';
  static const ccGetImpairStatus = 'ccGetImpairStatus';
  static const ccGetPool = 'ccGetPool';
  static const ccGetRules = 'ccGetRules';
  static const ccGetRunningConfig = 'ccGetRunningConfig';
  static const ccGetEffectiveConfig = 'ccGetEffectiveConfig';
  static const ccGetOutboundConfig = 'ccGetOutboundConfig';
  static const ccGetTailscaleStatus = 'ccGetTailscaleStatus';
  static const ccGetUrlViaOutbound = 'ccGetUrlViaOutbound';
  static const ccGetWireGuardStatus = 'ccGetWireGuardStatus';
  static const ccGetMasqueStatus = 'ccGetMasqueStatus';
  static const ccScheduleImpair = 'ccScheduleImpair';
  static const ccSetImpair = 'ccSetImpair';
  static const ccPauseClients = 'ccPauseClients';
  static const ccResumeClients = 'ccResumeClients';
  static const ccResyncForReopen = 'ccResyncForReopen';
  static const ccSelectOutbound = 'ccSelectOutbound';
  static const ccApplyPendingGroupPicks = 'ccApplyPendingGroupPicks';
  static const ccSetEndpointEnabled = 'ccSetEndpointEnabled';
  static const ccSetStatusFast = 'ccSetStatusFast';
  static const ccSetTailscaleExitNode = 'ccSetTailscaleExitNode';
  static const ccStartConnectionTest = 'ccStartConnectionTest';
  static const ccStartOpenConnectCallback = 'ccStartOpenConnectCallback';
  static const ccStartTaildropInbox = 'ccStartTaildropInbox';
  static const ccStartTailscalePing = 'ccStartTailscalePing';
  static const ccStartTailscaleStatus = 'ccStartTailscaleStatus';
  static const ccStopConnectionTest = 'ccStopConnectionTest';
  static const ccStopStunTest = 'ccStopStunTest'; // §774
  static const ccConnectionTestOnce = 'ccConnectionTestOnce';

  /// Задача 822 — `CommandClient.matchRoute` (ядро SPEC 139 §3.7).
  static const ccMatchRoute = 'ccMatchRoute'; // §779
  static const ccNetworkQualityTest = 'ccNetworkQualityTest'; // §778
  static const ccStopNetworkQualityTest = 'ccStopNetworkQualityTest'; // §778
  static const ccStunTest = 'ccStunTest'; // §774
  static const ccStopOpenConnectCallback = 'ccStopOpenConnectCallback';
  static const ccStopTaildropInbox = 'ccStopTaildropInbox';
  static const ccStopTailscalePing = 'ccStopTailscalePing';
  static const ccStopTailscaleStatus = 'ccStopTailscaleStatus';
  static const ccSubmitOpenConnectForm = 'ccSubmitOpenConnectForm';
  static const ccTaildropCancelReceiving = 'ccTaildropCancelReceiving';
  static const ccTaildropDelete = 'ccTaildropDelete';
  static const ccTaildropInboxSnapshot = 'ccTaildropInboxSnapshot';
  static const ccTaildropMarkRead = 'ccTaildropMarkRead';
  static const ccTaildropPickAndSend = 'ccTaildropPickAndSend';
  static const ccTaildropSave = 'ccTaildropSave';
  static const ccTaildropSendBytes = 'ccTaildropSendBytes';
  static const ccTailscaleLogin = 'ccTailscaleLogin';
  static const ccTailscaleLogout = 'ccTailscaleLogout';
  static const ccTakeOpenConnectOpenRequest = 'ccTakeOpenConnectOpenRequest';
  static const ccTakeRulesLinkRequest = 'ccTakeRulesLinkRequest';
  static const ccTakeTaildropOpenRequest = 'ccTakeTaildropOpenRequest';
  static const ccUrlTestGroup = 'ccUrlTestGroup';
  static const ccUrlTestOutbound = 'ccUrlTestOutbound';
  static const probeCancel = 'probeCancel';
  static const probeGetUrl = 'probeGetUrl';
  static const probeStunTest = 'probeStunTest'; // §774
  static const probeStart = 'probeStart';
  static const probeStop = 'probeStop';
  static const probeUrlTest = 'probeUrlTest';
  static const taildropBuildServiceFile = 'taildropBuildServiceFile';
  static const taildropClipState = 'taildropClipState';
  static const taildropServiceStats = 'taildropServiceStats';
}
