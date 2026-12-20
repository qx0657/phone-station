package dev.phonestation;

import android.content.Context;
import android.content.SharedPreferences;
import android.security.keystore.KeyGenParameterSpec;
import android.security.keystore.KeyProperties;
import java.nio.charset.StandardCharsets;
import java.security.GeneralSecurityException;
import java.security.KeyStore;
import java.util.Arrays;
import java.util.Base64;
import java.util.UUID;
import javax.crypto.Cipher;
import javax.crypto.KeyGenerator;
import javax.crypto.SecretKey;
import javax.crypto.spec.GCMParameterSpec;

/**
 * Persistent storage for the local loopback ADB RSA keypair, pairing flag, and auto-keep preference.
 * Private key bytes are AES-256-GCM encrypted under an Android Keystore key, never logged or exported.
 */
final class LocalAdbStore {
    private static final String PREFS = "local_adb_helper";
    private static final String KEY_ENC = "rsa_key_enc";
    private static final String PAIRED = "paired";
    private static final String AUTO_KEEP = "auto_keep";
    private static final String FAILURES = "failures";
    private static final String LAST_ATTEMPT = "last_attempt_ms";
    private static final String LAST_WIFI = "last_wifi_handle";
    private static final String LAST_ERROR = "last_error";
    private static final String REATTACH_TOKEN = "reattach_token";
    private static final String KEY_ALIAS = "phone_station_local_adb_v1";
    private static final String KEYSTORE = "AndroidKeyStore";
    private static final byte[] AAD = "phonestation-local-adb-key-v1".getBytes(StandardCharsets.US_ASCII);
    private static final Object LOCK = new Object();

    private static volatile LocalAdbKeyMaterial cachedKey;

    private LocalAdbStore() {}

    static boolean paired(Context context) {
        return prefs(context).getBoolean(PAIRED, false)
                && !prefs(context).getString(KEY_ENC, "").isEmpty();
    }

    static boolean setPaired(Context context, boolean paired) {
        SharedPreferences.Editor editor = prefs(context).edit().putBoolean(PAIRED, paired);
        if (paired) {
            editor.putInt(FAILURES, 0).putLong(LAST_ATTEMPT, 0L).putString(LAST_ERROR, "");
        }
        return editor.commit();
    }

    static boolean autoKeep(Context context) {
        return prefs(context).getBoolean(AUTO_KEEP, false);
    }

    static boolean setAutoKeep(Context context, boolean enabled) {
        SharedPreferences.Editor editor = prefs(context).edit().putBoolean(AUTO_KEEP, enabled);
        if (enabled) {
            editor.putInt(FAILURES, 0).putLong(LAST_ATTEMPT, 0L);
        }
        return editor.commit();
    }

    static int failures(Context context) {
        return prefs(context).getInt(FAILURES, 0);
    }

    static void setFailures(Context context, int failures) {
        prefs(context).edit().putInt(FAILURES, Math.max(0, failures)).commit();
    }

    static long lastAttemptMs(Context context) {
        return prefs(context).getLong(LAST_ATTEMPT, 0L);
    }

    static void setLastAttemptMs(Context context, long ms) {
        prefs(context).edit().putLong(LAST_ATTEMPT, ms).commit();
    }

    static long lastWifiHandle(Context context) {
        return prefs(context).getLong(LAST_WIFI, Long.MIN_VALUE);
    }

    static void setLastWifiHandle(Context context, long handle) {
        prefs(context).edit().putLong(LAST_WIFI, handle).commit();
    }

    static String lastError(Context context) {
        return prefs(context).getString(LAST_ERROR, "");
    }

    static void setLastError(Context context, String message) {
        prefs(context).edit().putString(LAST_ERROR, message == null ? "" : message).commit();
    }

    /** Per-device opaque secret used to authenticate UID 2000 helper re-attachment across app restarts. */
    static String reattachToken(Context context) {
        synchronized (LOCK) {
            SharedPreferences p = prefs(context);
            String existing = p.getString(REATTACH_TOKEN, "");
            if (existing.length() >= 32) {
                return existing;
            }
            String created = UUID.randomUUID().toString().replace("-", "")
                    + UUID.randomUUID().toString().replace("-", "");
            p.edit().putString(REATTACH_TOKEN, created).commit();
            return created;
        }
    }

    static void rotateReattachToken(Context context) {
        synchronized (LOCK) {
            String created = UUID.randomUUID().toString().replace("-", "")
                    + UUID.randomUUID().toString().replace("-", "");
            prefs(context).edit().putString(REATTACH_TOKEN, created).commit();
        }
    }

    static LocalAdbKeyMaterial getOrCreateKey(Context context) {
        synchronized (LOCK) {
            if (cachedKey != null) {
                return cachedKey;
            }
            String stored = prefs(context).getString(KEY_ENC, "");
            if (!stored.isEmpty()) {
                byte[] pkcs8 = decrypt(stored);
                if (pkcs8 != null) {
                    try {
                        LocalAdbKeyMaterial loaded = LocalAdbKeyMaterial.fromPkcs8(pkcs8);
                        cachedKey = loaded;
                        return loaded;
                    } finally {
                        Arrays.fill(pkcs8, (byte) 0);
                    }
                }
                // Keystore entry became unreadable; fall through and require fresh pairing.
                prefs(context).edit().putBoolean(PAIRED, false).remove(KEY_ENC).commit();
            }
            LocalAdbKeyMaterial fresh = LocalAdbKeyMaterial.generate();
            byte[] pkcs8 = fresh.encodedPkcs8();
            try {
                String encrypted = encrypt(pkcs8);
                if (!prefs(context).edit().putString(KEY_ENC, encrypted).putBoolean(PAIRED, false).commit()) {
                    throw new IllegalStateException("无法保存本机配对密钥");
                }
            } finally {
                Arrays.fill(pkcs8, (byte) 0);
            }
            cachedKey = fresh;
            return fresh;
        }
    }

    static LocalAdbKeyMaterial loadKeyIfPaired(Context context) {
        synchronized (LOCK) {
            if (!paired(context)) {
                return null;
            }
            return getOrCreateKey(context);
        }
    }

    /** Clears pairing state, auto-keep preference, and encrypted keypair. */
    static boolean clearPairing(Context context) {
        synchronized (LOCK) {
            cachedKey = null;
            rotateReattachToken(context);
            return prefs(context).edit()
                    .remove(KEY_ENC)
                    .putBoolean(PAIRED, false)
                    .putBoolean(AUTO_KEEP, false)
                    .putInt(FAILURES, 0)
                    .putLong(LAST_ATTEMPT, 0L)
                    .putString(LAST_ERROR, "")
                    .commit();
        }
    }

    private static SecretKey secretKey() throws GeneralSecurityException {
        KeyStore store = KeyStore.getInstance(KEYSTORE);
        try {
            store.load(null);
        } catch (java.io.IOException error) {
            throw new GeneralSecurityException(error);
        }
        if (store.containsAlias(KEY_ALIAS)) {
            return (SecretKey) store.getKey(KEY_ALIAS, null);
        }
        KeyGenerator generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, KEYSTORE);
        generator.init(new KeyGenParameterSpec.Builder(
                KEY_ALIAS, KeyProperties.PURPOSE_ENCRYPT | KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setKeySize(256)
                .build());
        return generator.generateKey();
    }

    private static String encrypt(byte[] plaintext) {
        try {
            Cipher cipher = Cipher.getInstance("AES/GCM/NoPadding");
            cipher.init(Cipher.ENCRYPT_MODE, secretKey());
            cipher.updateAAD(AAD);
            byte[] iv = cipher.getIV();
            byte[] body = cipher.doFinal(plaintext);
            byte[] packed = new byte[1 + iv.length + body.length];
            packed[0] = (byte) iv.length;
            System.arraycopy(iv, 0, packed, 1, iv.length);
            System.arraycopy(body, 0, packed, 1 + iv.length, body.length);
            return Base64.getEncoder().encodeToString(packed);
        } catch (GeneralSecurityException error) {
            throw new IllegalStateException("本机密钥加密失败", error);
        }
    }

    private static byte[] decrypt(String encoded) {
        try {
            byte[] packed = Base64.getDecoder().decode(encoded);
            if (packed.length < 1 + 12 + 16) {
                return null;
            }
            int ivLen = packed[0] & 0xff;
            if (ivLen != 12 || packed.length <= 1 + ivLen + 16) {
                return null;
            }
            Cipher cipher = Cipher.getInstance("AES/GCM/NoPadding");
            cipher.init(Cipher.DECRYPT_MODE, secretKey(), new GCMParameterSpec(128, packed, 1, ivLen));
            cipher.updateAAD(AAD);
            return cipher.doFinal(packed, 1 + ivLen, packed.length - 1 - ivLen);
        } catch (GeneralSecurityException | IllegalArgumentException error) {
            return null;
        }
    }

    private static SharedPreferences prefs(Context context) {
        return context.getApplicationContext().getSharedPreferences(PREFS, Context.MODE_PRIVATE);
    }
}
