package dev.phonestation;

import java.io.ByteArrayInputStream;
import java.io.ByteArrayOutputStream;
import java.math.BigInteger;
import java.net.Socket;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.nio.charset.StandardCharsets;
import java.security.GeneralSecurityException;
import java.security.KeyFactory;
import java.security.KeyPair;
import java.security.KeyPairGenerator;
import java.security.Principal;
import java.security.PrivateKey;
import java.security.SecureRandom;
import java.security.Signature;
import java.security.cert.CertificateFactory;
import java.security.cert.X509Certificate;
import java.security.interfaces.RSAPrivateKey;
import java.security.interfaces.RSAPublicKey;
import java.security.spec.PKCS8EncodedKeySpec;
import java.security.spec.RSAKeyGenParameterSpec;
import java.security.spec.RSAPublicKeySpec;
import java.util.Base64;
import javax.crypto.Cipher;
import javax.net.ssl.KeyManager;
import javax.net.ssl.SSLContext;
import javax.net.ssl.SSLEngine;
import javax.net.ssl.TrustManager;
import javax.net.ssl.X509ExtendedKeyManager;
import javax.net.ssl.X509ExtendedTrustManager;

/**
 * Local loopback ADB RSA-2048 identity: Android RSAPublicKey wire encoding,
 * zero-dependency DER self-signed X.509 certificate, and TLS 1.3 SSLContext.
 */
final class LocalAdbKeyMaterial {
    static final int ANDROID_PUBKEY_MODULUS_SIZE = 2048 / 8;
    static final int ANDROID_PUBKEY_MODULUS_SIZE_WORDS = ANDROID_PUBKEY_MODULUS_SIZE / 4;
    static final int RSA_PUBLIC_KEY_SIZE = 524;
    static final String DEFAULT_KEY_NAME = "phonestation@android";

    private static final byte[] LEGACY_SHA1_PADDING = new byte[] {
            0x00, 0x01, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1,
            -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1,
            -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1,
            -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1,
            -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1,
            -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1,
            -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1,
            -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1,
            -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1,
            -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1,
            -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1,
            -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1,
            -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1,
            -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1,
            -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1,
            -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1,
            -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1, 0x00,
            0x30, 0x21, 0x30, 0x09, 0x06, 0x05, 0x2b, 0x0e, 0x03, 0x02, 0x1a, 0x05, 0x00,
            0x04, 0x14
    };

    // OID 1.2.840.113549.1.1.11 (sha256WithRSAEncryption) + NULL
    private static final byte[] SHA256_WITH_RSA_ALG_ID = derSeq(concat(
            derOid(new byte[] {0x2a, (byte) 0x86, 0x48, (byte) 0x86, (byte) 0xf7, 0x0d, 0x01, 0x01, 0x0b}),
            new byte[] {0x05, 0x00}));
    // CN=00
    private static final byte[] SUBJECT_CN_00 = derSeq(derSet(derSeq(concat(
            derOid(new byte[] {0x55, 0x04, 0x03}),
            derUtf8("00")))));

    final RSAPrivateKey privateKey;
    final RSAPublicKey publicKey;
    final X509Certificate certificate;
    final byte[] adbPublicKey;
    private volatile SSLContext cachedContext;

    private LocalAdbKeyMaterial(RSAPrivateKey privateKey, RSAPublicKey publicKey, String keyName) {
        this.privateKey = privateKey;
        this.publicKey = publicKey;
        this.certificate = buildSelfSignedCertificate(privateKey, publicKey);
        this.adbPublicKey = encodeAdbPublicKey(publicKey, keyName);
    }

    static LocalAdbKeyMaterial generate() {
        return generate(DEFAULT_KEY_NAME);
    }

    static LocalAdbKeyMaterial generate(String keyName) {
        try {
            KeyPairGenerator generator = KeyPairGenerator.getInstance("RSA");
            generator.initialize(new RSAKeyGenParameterSpec(2048, RSAKeyGenParameterSpec.F4));
            KeyPair pair = generator.generateKeyPair();
            return new LocalAdbKeyMaterial((RSAPrivateKey) pair.getPrivate(), (RSAPublicKey) pair.getPublic(), keyName);
        } catch (GeneralSecurityException error) {
            throw new IllegalStateException(error);
        }
    }

    static LocalAdbKeyMaterial fromPkcs8(byte[] pkcs8PrivateKey) {
        return fromPkcs8(pkcs8PrivateKey, DEFAULT_KEY_NAME);
    }

    static LocalAdbKeyMaterial fromPkcs8(byte[] pkcs8PrivateKey, String keyName) {
        try {
            KeyFactory factory = KeyFactory.getInstance("RSA");
            RSAPrivateKey priv = (RSAPrivateKey) factory.generatePrivate(new PKCS8EncodedKeySpec(pkcs8PrivateKey));
            RSAPublicKey pub = (RSAPublicKey) factory.generatePublic(
                    new RSAPublicKeySpec(priv.getModulus(), RSAKeyGenParameterSpec.F4));
            return new LocalAdbKeyMaterial(priv, pub, keyName);
        } catch (GeneralSecurityException error) {
            throw new IllegalArgumentException("Invalid ADB RSA key", error);
        }
    }

    byte[] encodedPkcs8() {
        return privateKey.getEncoded();
    }

    byte[] signLegacyToken(byte[] token) {
        try {
            Cipher cipher = Cipher.getInstance("RSA/ECB/NoPadding");
            cipher.init(Cipher.ENCRYPT_MODE, privateKey);
            cipher.update(LEGACY_SHA1_PADDING);
            return cipher.doFinal(token);
        } catch (GeneralSecurityException error) {
            throw new IllegalStateException(error);
        }
    }

    SSLContext sslContext() {
        SSLContext existing = cachedContext;
        if (existing != null) {
            return existing;
        }
        try {
            SSLContext context = SSLContext.getInstance("TLSv1.3");
            context.init(new KeyManager[] {keyManager()}, new TrustManager[] {loopbackTrustManager()}, new SecureRandom());
            cachedContext = context;
            return context;
        } catch (GeneralSecurityException error) {
            throw new IllegalStateException(error);
        }
    }

    private X509ExtendedKeyManager keyManager() {
        return new X509ExtendedKeyManager() {
            private static final String ALIAS = "local-adb";

            @Override public String[] getClientAliases(String keyType, Principal[] issuers) {
                return "RSA".equals(keyType) ? new String[] {ALIAS} : null;
            }

            @Override public String chooseClientAlias(String[] keyType, Principal[] issuers, Socket socket) {
                if (keyType == null) { return null; }
                for (String type : keyType) {
                    if ("RSA".equals(type)) { return ALIAS; }
                }
                return null;
            }

            @Override public String[] getServerAliases(String keyType, Principal[] issuers) {
                return "RSA".equals(keyType) ? new String[] {ALIAS} : null;
            }

            @Override public String chooseServerAlias(String keyType, Principal[] issuers, Socket socket) {
                return "RSA".equals(keyType) ? ALIAS : null;
            }

            @Override public X509Certificate[] getCertificateChain(String alias) {
                return ALIAS.equals(alias) ? new X509Certificate[] {certificate} : null;
            }

            @Override public PrivateKey getPrivateKey(String alias) {
                return ALIAS.equals(alias) ? privateKey : null;
            }
        };
    }

    /** Only used on loopback 127.0.0.1 to Android's adbd, whose cert is self-signed and ephemeral. */
    private static X509ExtendedTrustManager loopbackTrustManager() {
        return new X509ExtendedTrustManager() {
            @Override public void checkClientTrusted(X509Certificate[] chain, String authType, Socket socket) {}
            @Override public void checkClientTrusted(X509Certificate[] chain, String authType, SSLEngine engine) {}
            @Override public void checkClientTrusted(X509Certificate[] chain, String authType) {}
            @Override public void checkServerTrusted(X509Certificate[] chain, String authType, Socket socket) {}
            @Override public void checkServerTrusted(X509Certificate[] chain, String authType, SSLEngine engine) {}
            @Override public void checkServerTrusted(X509Certificate[] chain, String authType) {}
            @Override public X509Certificate[] getAcceptedIssuers() { return new X509Certificate[0]; }
        };
    }

    static byte[] encodeAdbPublicKey(RSAPublicKey publicKey, String name) {
        BigInteger modulus = publicKey.getModulus();
        BigInteger r32 = BigInteger.ONE.shiftLeft(32);
        BigInteger n0inv = modulus.remainder(r32).modInverse(r32).negate();
        BigInteger r = BigInteger.ONE.shiftLeft(ANDROID_PUBKEY_MODULUS_SIZE * 8);
        BigInteger rr = r.modPow(BigInteger.TWO, modulus);

        ByteBuffer buffer = ByteBuffer.allocate(RSA_PUBLIC_KEY_SIZE).order(ByteOrder.LITTLE_ENDIAN);
        buffer.putInt(ANDROID_PUBKEY_MODULUS_SIZE_WORDS);
        buffer.putInt(n0inv.intValue());
        putAdbWords(buffer, modulus);
        putAdbWords(buffer, rr);
        buffer.putInt(publicKey.getPublicExponent().intValue());

        byte[] base64 = Base64.getEncoder().encode(buffer.array());
        byte[] suffix = (" " + name + "\0").getBytes(StandardCharsets.UTF_8);
        byte[] result = new byte[base64.length + suffix.length];
        System.arraycopy(base64, 0, result, 0, base64.length);
        System.arraycopy(suffix, 0, result, base64.length, suffix.length);
        return result;
    }

    private static void putAdbWords(ByteBuffer buffer, BigInteger value) {
        BigInteger r32 = BigInteger.ONE.shiftLeft(32);
        BigInteger remaining = value;
        for (int i = 0; i < ANDROID_PUBKEY_MODULUS_SIZE_WORDS; i++) {
            BigInteger[] qr = remaining.divideAndRemainder(r32);
            remaining = qr[0];
            buffer.putInt(qr[1].intValue());
        }
    }

    /** Minimal DER X.509 v3 self-signed certificate (CN=00, 1970-01-01 .. 2048-01-01, SHA256withRSA). */
    static X509Certificate buildSelfSignedCertificate(RSAPrivateKey privateKey, RSAPublicKey publicKey) {
        try {
            byte[] version = derExplicit(0, derInteger(BigInteger.valueOf(2))); // v3
            byte[] serial = derInteger(BigInteger.ONE);
            byte[] validity = derSeq(concat(
                    derUtcTime("700101000000Z"),
                    derUtcTime("480101000000Z")));
            byte[] spki = publicKey.getEncoded();
            byte[] tbs = derSeq(concat(version, serial, SHA256_WITH_RSA_ALG_ID,
                    SUBJECT_CN_00, validity, SUBJECT_CN_00, spki));

            Signature signer = Signature.getInstance("SHA256withRSA");
            signer.initSign(privateKey);
            signer.update(tbs);
            byte[] sig = signer.sign();

            byte[] certDer = derSeq(concat(tbs, SHA256_WITH_RSA_ALG_ID, derBitString(sig)));
            return (X509Certificate) CertificateFactory.getInstance("X.509")
                    .generateCertificate(new ByteArrayInputStream(certDer));
        } catch (GeneralSecurityException error) {
            throw new IllegalStateException("Failed to build local ADB certificate", error);
        }
    }

    private static byte[] derTag(int tag, byte[] content) {
        ByteArrayOutputStream out = new ByteArrayOutputStream(content.length + 5);
        out.write(tag);
        writeDerLength(out, content.length);
        out.write(content, 0, content.length);
        return out.toByteArray();
    }

    private static void writeDerLength(ByteArrayOutputStream out, int length) {
        if (length < 0x80) {
            out.write(length);
        } else if (length < 0x100) {
            out.write(0x81);
            out.write(length);
        } else {
            out.write(0x82);
            out.write((length >>> 8) & 0xff);
            out.write(length & 0xff);
        }
    }

    private static byte[] derSeq(byte[] content) { return derTag(0x30, content); }
    private static byte[] derSet(byte[] content) { return derTag(0x31, content); }
    private static byte[] derExplicit(int tagNo, byte[] content) { return derTag(0xa0 | tagNo, content); }
    private static byte[] derInteger(BigInteger value) { return derTag(0x02, value.toByteArray()); }
    private static byte[] derOid(byte[] encodedOid) { return derTag(0x06, encodedOid); }
    private static byte[] derUtf8(String value) { return derTag(0x0c, value.getBytes(StandardCharsets.UTF_8)); }
    private static byte[] derUtcTime(String utc) { return derTag(0x17, utc.getBytes(StandardCharsets.US_ASCII)); }

    private static byte[] derBitString(byte[] bytes) {
        byte[] content = new byte[bytes.length + 1];
        content[0] = 0; // 0 unused bits
        System.arraycopy(bytes, 0, content, 1, bytes.length);
        return derTag(0x03, content);
    }

    private static byte[] concat(byte[]... parts) {
        int total = 0;
        for (byte[] p : parts) { total += p.length; }
        byte[] out = new byte[total];
        int offset = 0;
        for (byte[] p : parts) {
            System.arraycopy(p, 0, out, offset, p.length);
            offset += p.length;
        }
        return out;
    }
}
