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
  postgresNotPublished = true;
  redisNotPublished = true;
  stateDirOnDataApps = true;
  gaiConfMounted = true;
  envFileUsed = true;
  secretsNotInNix = true;
  runModeIsStandard = true;
  autoSetupEnabled = true;
  databaseIsInternal = true;
  redisIsInternal = true;
  imagePinnedNotLatest = true;
  appImageFromGhcr = true;
  depsUseDaocloudMirror = true;
  appDropsCapabilities = true;
  appKeepsSandboxSetuid = true;
  redisDropsCapabilities = true;
  dataDirIsPersistent = true;
  noNewPrivileges = true;
  isolatedNetwork = true;
  waitsForHealthyDeps = true;
  prepareIsOneshot = true;
  containersRequirePrepare = true;
  postgresCheckpointsSuppressed = true;
  healthProbeIsLive = true;
  requiredUnitsCoverStack = true;
}
