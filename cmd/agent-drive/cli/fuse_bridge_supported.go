package cli

import (
	"fmt"

	agentdrivefuse "github.com/Stevepyl/agent-drive/pkg/fuse"
	"github.com/Stevepyl/agent-drive/pkg/vaultfs"
)

func mountFuseImpl(opts *mountFuseOptions) error {
	if opts.OmitProcessStateCredentials {
		if err := hardenMountCredentialProcess(); err != nil {
			return fmt.Errorf("protect non-persistent mount credential: %w", err)
		}
	}
	var defaultOwner *agentdrivefuse.Owner
	if opts.DefaultOwner != "" {
		owner, err := agentdrivefuse.ParseOwner(opts.DefaultOwner)
		if err != nil {
			return err
		}
		defaultOwner = owner
	}
	mode, err := toAgentDriveFuseSyncMode(opts.SyncMode)
	if err != nil {
		return err
	}
	writePolicy, err := toAgentDriveFuseWritePolicy(opts.WritePolicy)
	if err != nil {
		return err
	}
	return agentdrivefuse.Mount(&agentdrivefuse.MountOptions{
		Server:                      opts.Server,
		APIKey:                      opts.APIKey,
		Token:                       opts.Token,
		MountPoint:                  opts.MountPoint,
		RemoteRoot:                  opts.RemoteRoot,
		CacheDir:                    opts.CacheDir,
		CacheSize:                   opts.CacheSize,
		ReadCacheMaxFileBytes:       opts.ReadCacheMaxFileBytes,
		ReadCacheTTL:                opts.ReadCacheTTL,
		DiskReadCacheSize:           opts.DiskReadCacheSize,
		DiskReadCacheFreeRatio:      opts.DiskReadCacheFreeRatio,
		DirTTL:                      opts.DirTTL,
		AttrTTL:                     opts.AttrTTL,
		EntryTTL:                    opts.EntryTTL,
		FlushDebounce:               opts.FlushDebounce,
		LookupRetryCount:            opts.LookupRetryCount,
		LookupRetryTimeout:          opts.LookupRetryTimeout,
		LegacyDirStatFallback:       opts.LegacyDirStatFallback,
		ReadDirPrefetch:             opts.ReadDirPrefetch,
		PrefetchMaxFiles:            opts.PrefetchMaxFiles,
		PrefetchMaxFileBytes:        opts.PrefetchMaxFileBytes,
		PrefetchMaxBytes:            opts.PrefetchMaxBytes,
		PrefetchTimeout:             opts.PrefetchTimeout,
		TrustLocalEvents:            opts.TrustLocalEvents,
		SyncMode:                    mode,
		WritePolicy:                 writePolicy,
		WritebackLazyStaging:        opts.WritebackLazyStaging,
		WritebackSyncWindow:         opts.WritebackSyncWindow,
		Profile:                     opts.Profile,
		LayerRef:                    opts.LayerRef,
		CheckpointRef:               opts.CheckpointRef,
		LocalRoot:                   opts.LocalRoot,
		LocalOnlyPatterns:           opts.LocalOnlyPatterns,
		LocalGitignoreAwarePatterns: opts.LocalGitignoreAwarePatterns,
		RemoteOnlyPatterns:          opts.RemoteOnlyPatterns,
		// The CLI resolves the effective profile (builtin or custom) into the
		// pattern lists above, so FUSE must not add builtin defaults again by
		// profile name.
		DisableBuiltinOverlayDefaults: true,
		AppendLogPatterns:             opts.AppendLogPatterns,
		PackPaths:                     opts.PackPaths,
		ExtentPaths:                   opts.ExtentPaths,
		UploadConcurrency:             opts.UploadConcurrency,
		DirCacheMaxEntries:            opts.DirCacheMaxEntries,
		CommitQueueMaxPending:         opts.CommitQueueMaxPending,
		WriteBackBatchWindow:          opts.WriteBackBatchWindow,
		WriteBackBatchMaxFiles:        opts.WriteBackBatchMaxFiles,
		WriteBackBatchMaxBytes:        opts.WriteBackBatchMaxBytes,
		WriteCacheFreeRatio:           opts.WriteCacheFreeRatio,
		WriteCacheSizeMB:              opts.WriteCacheSizeMB,
		ReadConcurrency:               opts.ReadConcurrency,
		ParallelReadConcurrency:       opts.ParallelReadConcurrency,
		ParallelReadBlockSize:         opts.ParallelReadBlockSize,
		SyncRead:                      opts.SyncRead,
		DirectMountStrict:             opts.DirectMountStrict,
		GVisorCompat:                  opts.GVisorCompat,
		LegacyInterruptibleMutations:  opts.LegacyInterruptibleMutations,
		AllowOther:                    opts.AllowOther,
		ReadOnly:                      opts.ReadOnly,
		Debug:                         opts.Debug,
		PerfCounters:                  opts.PerfCounters,
		EnableGitWorkspaces:           opts.LocalRoot != "",
		Extensions:                    opts.Extensions,
		Profiling: agentdrivefuse.ProfilingOptions{
			CPUProfileDuration:  opts.ProfileCPUDuration,
			CPUProfileInterval:  opts.ProfileCPUInterval,
			HeapProfilePath:     opts.ProfileHeap,
			ProfileDir:          opts.ProfileDir,
			HeapProfileInterval: opts.ProfileHeapInterval,
			PprofAddr:           opts.PprofAddr,
			PerfSamplesPath:     opts.PerfSamplesPath,
			PerfSampleInterval:  opts.PerfSampleInterval,
			PerfMaxSamples:      opts.PerfMaxSamples,
			PerfMaxSampleFiles:  opts.PerfMaxSampleFiles,
			PerfMaxProfileFiles: opts.PerfMaxProfileFiles,
		},
		Supervised: opts.Supervised,
		// Supervised workers do not own the global pidfile; the supervisor does.
		SkipProcessState:            opts.Supervised,
		OmitProcessStateCredentials: opts.OmitProcessStateCredentials,
		DefaultOwner:                defaultOwner,
	})
}

func mountVaultImpl(opts *vaultMountOptions) error {
	return vaultfs.MountVault(&vaultfs.VaultMountOptions{
		Server:     opts.Server,
		APIKey:     opts.APIKey,
		Token:      opts.Token,
		MountPoint: opts.MountPoint,
		DirTTL:     opts.DirTTL,
		AllowOther: opts.AllowOther,
		Debug:      opts.Debug,
	})
}

func toAgentDriveFuseSyncMode(mode fuseSyncMode) (agentdrivefuse.SyncMode, error) {
	switch mode {
	case fuseSyncModeAuto:
		return agentdrivefuse.SyncAuto, nil
	case fuseSyncModeInteractive:
		return agentdrivefuse.SyncInteractive, nil
	case fuseSyncModeStrict:
		return agentdrivefuse.SyncStrict, nil
	default:
		return agentdrivefuse.SyncAuto, fmt.Errorf("unknown sync mode %q", mode)
	}
}

func toAgentDriveFuseWritePolicy(policy fuseWritePolicy) (agentdrivefuse.WritePolicy, error) {
	switch policy {
	case fuseWritePolicyWriteBack:
		return agentdrivefuse.WritePolicyWriteBack, nil
	case fuseWritePolicyCloseSync:
		return agentdrivefuse.WritePolicyCloseSync, nil
	case fuseWritePolicyWriteSync:
		return agentdrivefuse.WritePolicyWriteSync, nil
	default:
		return agentdrivefuse.WritePolicyWriteBack, fmt.Errorf("unknown write policy %q", policy)
	}
}
