package dev.phonestation;

import java.util.Optional;

/** 共享停止、配对读取与铃声试听取消的强类型边界契约（纯 Java 17）。 */
interface SharingStopContract {
    record PairingSnapshot(
            RedesignContract.PairingReadStatus status,
            int deviceCount,
            Optional<String> errorCode) {
        public PairingSnapshot {
            if (status == null || deviceCount < 0) {
                throw new IllegalArgumentException("pairingSnapshot");
            }
            errorCode = errorCode == null ? Optional.empty() : errorCode;
            if (status == RedesignContract.PairingReadStatus.PAIRED && deviceCount == 0) {
                throw new IllegalArgumentException("paired_without_devices");
            }
            if (status == RedesignContract.PairingReadStatus.UNPAIRED && deviceCount != 0) {
                throw new IllegalArgumentException("unpaired_with_devices");
            }
            if (status == RedesignContract.PairingReadStatus.READ_FAILED && errorCode.isEmpty()) {
                throw new IllegalArgumentException("missing_error_code");
            }
        }
    }

    record MicrophoneStopReport(
            boolean leaseMatched,
            boolean preferenceSaved,
            boolean captureReleased,
            RedesignContract.StopFault fault,
            DeskContract.Use phaseAfter) {
        public MicrophoneStopReport {
            if (fault == null || phaseAfter == null) {
                throw new IllegalArgumentException("microphoneStopReport");
            }
            if (!leaseMatched && (preferenceSaved || captureReleased)) {
                throw new IllegalArgumentException("stale_lease_must_not_mutate");
            }
        }
    }

    record ProjectionStopReport(
            DeskContract.StopResult result,
            DeskContract.Use phaseAfter) {
        public ProjectionStopReport {
            if (result == null || phaseAfter == null) {
                throw new IllegalArgumentException("projectionStopReport");
            }
        }
    }

    interface PreviewHandle {
        void stop();
        boolean isActive();
    }

    interface StopController {
        MicrophoneStopReport stopMicrophone(RedesignContract.LeaseRef expected);
        MicrophoneStopReport retryMicrophonePreferenceOff();
        ProjectionStopReport stopProjection(DeskContract.SessionKey expected);
    }
}
