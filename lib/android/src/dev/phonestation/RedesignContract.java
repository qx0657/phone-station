package dev.phonestation;

import java.util.List;
import java.util.Optional;
import java.util.UUID;

/** 手机工位 Android「留白版」纯 Java 视图契约。仅定义输入、输出、状态枚举与不变量，不依赖 Android Framework。 */
interface RedesignContract {
    enum HeroBadge { CONNECTED, CHECKING, DISCONNECTED, UNPAIRED, PAIR_UNKNOWN, PAUSED }
    enum RouteIcon { LOCAL_USB, LOCAL_WIFI, LOCAL_GENERIC, REMOTE_ONLINE, CHECKING, UNCONFIGURED, OFFLINE }
    enum ActionIntent {
        SEND_FILE, WAIT_DELIVERY, RESUME_STATION, PAIR_DEVICE,
        RELOAD_PAIRING, RELOAD_JOURNAL, CHECK_TARGETS, CHECK_CONNECTION
    }
    enum Tone { NEUTRAL, POSITIVE, ATTENTION, DANGER }
    enum IconKey {
        HOME, CAPABILITY, ACTIVITY, SETTINGS, SEND, PAUSE, PLAY, RETRY, PAIR,
        LOCAL, USB, WIFI, REMOTE, MIC, SCREEN, CLIPBOARD, NOTIFY, PROMPT,
        FOLDER, EDIT, OPEN, CAPTURE, AWAKE, TORCH, SHELL, MCP, CLOCK, ALERT, CHECK, SHIELD
    }
    enum SharingKind { MICROPHONE, PROJECTION }
    enum SharingAction { STOP, VERIFY, DISABLED_STOPPING }
    enum StopFault {
        NONE, STALE, ALREADY_REQUESTED, PREFERENCE_SAVE_FAILED,
        RELEASE_UNVERIFIED, NO_HOOK, IO_ERROR
    }
    enum CapabilityGate {
        NONE, SENSITIVE_CONFIRM, STOP_ACTIVE_MIC, VERIFY_ACTIVE_MIC, RETRY_MIC_SAVE
    }
    enum PairingReadStatus { PAIRED, UNPAIRED, READ_FAILED }
    enum LocalTransport { UNKNOWN, USB, WIFI }

    record Viewport(int widthDp, float fontScale) {
        public Viewport {
            if (widthDp <= 0 || !Float.isFinite(fontScale) || fontScale <= 0f) {
                throw new IllegalArgumentException("viewport");
            }
        }
        boolean isUrgentFirst() { return fontScale >= 1.95f; }
        boolean isLargeFont() { return fontScale > 1.3f; }
        int horizontalMarginDp() { return widthDp <= 274 ? 12 : widthDp <= 330 ? 16 : 22; }
    }

    record LeaseRef(DeskContract.Media media, String id, UUID instance, long epoch) {
        public LeaseRef {
            if (media == null || id == null || id.isEmpty() || instance == null || epoch < 0) {
                throw new IllegalArgumentException("lease");
            }
        }
        DeskContract.SessionKey toSessionKey() {
            return new DeskContract.SessionKey(media, id, instance);
        }
    }

    record ShortcutSummary(
            String clipboardLabel, Tone clipboardTone,
            String notifyLabel, Tone notifyTone,
            String mcpLabel, Tone mcpTone) {
        public ShortcutSummary {
            if (clipboardLabel == null || clipboardTone == null
                    || notifyLabel == null || notifyTone == null
                    || mcpLabel == null || mcpTone == null) {
                throw new IllegalArgumentException("shortcuts");
            }
        }
    }

    record HomeInput(
            DeskContract.Facts facts,
            PairingReadStatus pairingStatus,
            LocalTransport localTransport,
            Optional<LeaseRef> micLease,
            Optional<LeaseRef> projectionLease,
            boolean micStopping,
            boolean micVerifyStop,
            boolean micSaveFailed,
            boolean projectionStopping,
            ShortcutSummary shortcuts,
            Viewport viewport) {
        public HomeInput {
            if (facts == null || pairingStatus == null || localTransport == null
                    || shortcuts == null || viewport == null) {
                throw new IllegalArgumentException("homeInput");
            }
            micLease = micLease == null ? Optional.empty() : micLease;
            projectionLease = projectionLease == null ? Optional.empty() : projectionLease;
        }
    }

    record RouteChip(
            DeskContract.Route route,
            RouteIcon icon,
            String label,
            Tone tone,
            boolean online) {
        public RouteChip {
            if (route == null || icon == null || label == null || label.isEmpty() || tone == null) {
                throw new IllegalArgumentException("routeChip");
            }
        }
    }

    record HeroModel(
            HeroBadge badge,
            boolean activeVisual,
            String title,
            String accessibilityLabel,
            boolean showRoutes,
            List<RouteChip> routes,
            Optional<String> guidance) {
        public HeroModel {
            if (badge == null || title == null || title.isEmpty()
                    || accessibilityLabel == null || accessibilityLabel.isEmpty()) {
                throw new IllegalArgumentException("hero");
            }
            routes = routes == null ? List.of() : List.copyOf(routes);
            guidance = guidance == null ? Optional.empty() : guidance;
        }
    }

    record ActionBarModel(
            ActionIntent primaryIntent,
            String primaryLabel,
            IconKey primaryIcon,
            boolean showPause,
            boolean pauseNeedsConfirm,
            Optional<String> pauseConfirmMessage) {
        public ActionBarModel {
            if (primaryIntent == null || primaryLabel == null || primaryLabel.isEmpty() || primaryIcon == null) {
                throw new IllegalArgumentException("actionBar");
            }
            pauseConfirmMessage = pauseConfirmMessage == null ? Optional.empty() : pauseConfirmMessage;
            if (pauseNeedsConfirm && pauseConfirmMessage.isEmpty()) {
                throw new IllegalArgumentException("pauseConfirmMessage");
            }
        }
    }

    record SharingItem(
            SharingKind kind,
            Optional<LeaseRef> lease,
            DeskContract.Use phase,
            String title,
            String subtitle,
            SharingAction action,
            String actionLabel,
            String actionDescription) {
        public SharingItem {
            if (kind == null || phase == null || title == null || title.isEmpty()
                    || subtitle == null || action == null || actionLabel == null || actionLabel.isEmpty()
                    || actionDescription == null || actionDescription.isEmpty()) {
                throw new IllegalArgumentException("sharingItem");
            }
            lease = lease == null ? Optional.empty() : lease;
        }
    }

    record NudgeBanner(IconKey icon, String label, Tone tone, String actionKey) {
        public NudgeBanner {
            if (icon == null || label == null || label.isEmpty() || tone == null
                    || actionKey == null || actionKey.isEmpty()) {
                throw new IllegalArgumentException("nudge");
            }
        }
    }

    record ShortcutRow(
            IconKey icon,
            String title,
            String statusLabel,
            Tone tone,
            DeskContract.Destination destination) {
        public ShortcutRow {
            if (icon == null || title == null || title.isEmpty()
                    || statusLabel == null || tone == null || destination == null) {
                throw new IllegalArgumentException("shortcutRow");
            }
        }
    }

    record HomeViewModel(
            boolean urgentFirst,
            HeroModel hero,
            ActionBarModel actions,
            List<SharingItem> activeSharing,
            Optional<NudgeBanner> micSaveNudge,
            Optional<String> noTargetHint,
            Optional<NudgeBanner> pendingSendNudge,
            List<ShortcutRow> shortcuts) {
        public HomeViewModel {
            if (hero == null || actions == null) {
                throw new IllegalArgumentException("homeViewModel");
            }
            activeSharing = activeSharing == null ? List.of() : List.copyOf(activeSharing);
            micSaveNudge = micSaveNudge == null ? Optional.empty() : micSaveNudge;
            noTargetHint = noTargetHint == null ? Optional.empty() : noTargetHint;
            pendingSendNudge = pendingSendNudge == null ? Optional.empty() : pendingSendNudge;
            shortcuts = shortcuts == null ? List.of() : List.copyOf(shortcuts);
        }
    }

    record CapabilityInput(
            DeskContract.Facts facts,
            boolean micActive,
            boolean micStopping,
            boolean micVerifyStop,
            boolean micSaveFailed,
            boolean projectionActive,
            boolean projectionStopping,
            int selectedNotifyApps,
            boolean notifyPermissionMissing,
            boolean notifyListenerReady,
            boolean macReady,
            boolean serviceAvailable) {
        public CapabilityInput {
            if (facts == null || selectedNotifyApps < 0) {
                throw new IllegalArgumentException("capabilityInput");
            }
        }
    }

    record CapabilityItemModel(
            DeskContract.Feature feature,
            String key,
            IconKey icon,
            String title,
            String hint,
            Tone hintTone,
            boolean checked,
            boolean selectedUnknown,
            CapabilityGate toggleGate,
            DeskContract.Destination detailDestination) {
        public CapabilityItemModel {
            if (feature == null || key == null || key.isEmpty() || icon == null
                    || title == null || title.isEmpty() || hint == null || hintTone == null
                    || toggleGate == null || detailDestination == null) {
                throw new IllegalArgumentException("capabilityItem");
            }
        }
    }

    record CapabilityGroupModel(
            DeskContract.Group group,
            String title,
            List<CapabilityItemModel> items) {
        public CapabilityGroupModel {
            if (group == null || title == null || title.isEmpty()) {
                throw new IllegalArgumentException("capabilityGroup");
            }
            items = items == null ? List.of() : List.copyOf(items);
        }
    }

    record CapabilityViewModel(
            Optional<NudgeBanner> pausedNudge,
            List<CapabilityGroupModel> groups) {
        public CapabilityViewModel {
            pausedNudge = pausedNudge == null ? Optional.empty() : pausedNudge;
            groups = groups == null ? List.of() : List.copyOf(groups);
        }
    }

    record ActivityInput(
            DeskContract.History serverHistory,
            SendContract.Recovery localRecovery,
            Optional<SendContract.State> inflightSend,
            long nowMillis,
            long todayStartMillis,
            long yesterdayStartMillis) {
        public ActivityInput {
            if (serverHistory == null || localRecovery == null || nowMillis < 0
                    || todayStartMillis < 0 || yesterdayStartMillis < 0) {
                throw new IllegalArgumentException("activityInput");
            }
            inflightSend = inflightSend == null ? Optional.empty() : inflightSend;
        }
    }

    record ActivityRowModel(
            DeskContract.Origin origin,
            String id,
            IconKey icon,
            String title,
            String meta,
            String statusLabel,
            Tone statusTone,
            boolean allowResend) {
        public ActivityRowModel {
            if (origin == null || id == null || id.isEmpty() || icon == null
                    || title == null || title.isEmpty() || meta == null
                    || statusLabel == null || statusLabel.isEmpty() || statusTone == null) {
                throw new IllegalArgumentException("activityRow");
            }
            if (allowResend) {
                throw new IllegalArgumentException("resend_forbidden");
            }
        }
    }

    record ActivityViewModel(
            boolean showEmptyState,
            Optional<NudgeBanner> localJournalError,
            List<ActivityRowModel> needsAttention,
            Optional<ActivityRowModel> currentSend,
            Optional<NudgeBanner> receiptError,
            List<ActivityRowModel> todayRows,
            List<ActivityRowModel> yesterdayRows,
            List<ActivityRowModel> earlierRows) {
        public ActivityViewModel {
            localJournalError = localJournalError == null ? Optional.empty() : localJournalError;
            needsAttention = needsAttention == null ? List.of() : List.copyOf(needsAttention);
            currentSend = currentSend == null ? Optional.empty() : currentSend;
            receiptError = receiptError == null ? Optional.empty() : receiptError;
            todayRows = todayRows == null ? List.of() : List.copyOf(todayRows);
            yesterdayRows = yesterdayRows == null ? List.of() : List.copyOf(yesterdayRows);
            earlierRows = earlierRows == null ? List.of() : List.copyOf(earlierRows);
        }
    }

    interface Projector {
        HomeViewModel projectHome(HomeInput input);
        CapabilityViewModel projectCapabilities(CapabilityInput input);
        ActivityViewModel projectActivity(ActivityInput input);
    }
}
