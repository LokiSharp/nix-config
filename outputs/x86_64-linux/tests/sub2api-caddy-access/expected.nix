_:
{
  vhostProxiesLocal = true;
  vhostPreservesHost = true;
  vhostForwardsProto = true;
  vhostFlushesSse = true;
  httpVhostProxiesLocal = true;
  httpVhostHasNoTls = true;
  portNotGloballyOpened = true;
  portsPublishedOnLoopback = true;
  postgresIsOnHost = true;
  redisNotPublished = true;
  stateDirOnDataApps = true;
  gaiConfMounted = true;
  envFileUsed = true;
  secretsNotInNix = true;
  runModeIsStandard = true;
  autoSetupEnabled = true;
  databaseIsDedicated = true;
  databaseUsesRestrictedBridge = true;
  redisIsInternal = true;
  imagePinnedNotLatest = true;
  appImageFromGhcr = true;
  redisUsesDaocloudMirror = true;
  appDropsCapabilities = true;
  appKeepsSandboxSetuid = true;
  redisDropsCapabilities = true;
  dataDirIsPersistent = true;
  noNewPrivileges = true;
  isolatedNetwork = true;
  upstreamPolicy = true;
  redisReady = true;
  waitsForHealthyDeps = true;
  prepareIsOneshot = true;
  containersRequirePrepare = true;
  healthProbeIsLive = true;
  requiredUnitsCoverStack = true;
}
