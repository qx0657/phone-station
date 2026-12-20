package dev.phonestation;

import java.math.BigInteger;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.nio.charset.StandardCharsets;
import java.security.GeneralSecurityException;
import java.security.MessageDigest;
import java.security.SecureRandom;
import java.util.Arrays;
import javax.crypto.Cipher;
import javax.crypto.Mac;
import javax.crypto.spec.GCMParameterSpec;
import javax.crypto.spec.SecretKeySpec;

/**
 * BoringSSL-compatible SPAKE2 over Ed25519 plus ADB pairing HKDF-SHA256 / AES-128-GCM framing.
 * Zero Android dependencies so the full crypto path runs on desktop JDK 17 in build checks.
 */
final class LocalAdbSpake2 {
    static final int MSG_SIZE = 32;
    static final int KEY_SIZE = 64;
    static final byte[] ADB_CLIENT_NAME = withNul("adb pair client");
    static final byte[] ADB_SERVER_NAME = withNul("adb pair server");
    private static final byte[] HKDF_INFO = "adb pairing_auth aes-128-gcm key".getBytes(StandardCharsets.US_ASCII);
    private static final int GCM_TAG_BITS = 128;
    private static final int GCM_NONCE_LEN = 12;

    enum Role { ALICE, BOB }

    static final BigInteger P = BigInteger.ONE.shiftLeft(255).subtract(BigInteger.valueOf(19));
    static final BigInteger L = BigInteger.ONE.shiftLeft(252)
            .add(new BigInteger("27742317777372353535851937790883648493"));
    private static final BigInteger D = BigInteger.valueOf(-121665)
            .multiply(BigInteger.valueOf(121666).modInverse(P)).mod(P);
    private static final BigInteger D2 = D.shiftLeft(1).mod(P);
    private static final BigInteger SQRT_M1 = BigInteger.TWO.modPow(P.subtract(BigInteger.ONE).shiftRight(2), P);
    private static final BigInteger EXP_P3_8 = P.add(BigInteger.valueOf(3)).shiftRight(3);

    static final Point IDENTITY = new Point(BigInteger.ZERO, BigInteger.ONE, BigInteger.ONE, BigInteger.ZERO);
    static final Point BASE;
    static final Point POINT_M;
    static final Point POINT_N;

    static {
        BigInteger by = BigInteger.valueOf(4).multiply(BigInteger.valueOf(5).modInverse(P)).mod(P);
        byte[] bEnc = encodeLittleEndian(by, 32);
        BASE = decodePoint(bEnc);
        if (BASE == null) {
            throw new IllegalStateException("Ed25519 base point");
        }
        POINT_M = affinePoint(
                new BigInteger("31406539342727633121250288103050113562375374900226415211311216773867585644232"),
                new BigInteger("21177308356423958466833845032658859666296341766942662650232962324899758529114"));
        POINT_N = affinePoint(
                new BigInteger("49918732221787544735331783592030787422991506689877079631459872391322455579424"),
                new BigInteger("54629554431565467720832445949441049581317094546788069926228343916274969994000"));
    }

    private final Role role;
    private final byte[] myName;
    private final byte[] theirName;
    private final boolean disablePasswordScalarHack;
    private BigInteger privateKey;
    private BigInteger passwordScalar;
    private byte[] passwordHash;
    private byte[] myMsg;
    private int state; // 0=init, 1=msg_generated, 2=key_generated

    LocalAdbSpake2(Role role, byte[] myName, byte[] theirName) {
        this(role, myName, theirName, false);
    }

    LocalAdbSpake2(Role role, byte[] myName, byte[] theirName, boolean disablePasswordScalarHack) {
        this.role = role;
        this.myName = myName.clone();
        this.theirName = theirName.clone();
        this.disablePasswordScalarHack = disablePasswordScalarHack;
    }

    byte[] generateMsg(byte[] password) {
        byte[] random = new byte[64];
        new SecureRandom().nextBytes(random);
        return generateMsg(password, random);
    }

    byte[] generateMsg(byte[] password, byte[] random64) {
        if (state != 0) {
            throw new IllegalStateException("SPAKE2 state");
        }
        if (random64.length != 64) {
            throw new IllegalArgumentException("random64");
        }
        BigInteger x0 = fromLittleEndian(random64).mod(L);
        privateKey = x0.shiftLeft(3);
        Point pub = scalarMult(BASE, privateKey);

        passwordHash = sha512(password);
        BigInteger w = fromLittleEndian(passwordHash).mod(L);
        if (!disablePasswordScalarHack) {
            if (w.testBit(0)) {
                w = w.add(L);
            }
            if (w.testBit(1)) {
                w = w.add(L.shiftLeft(1));
            }
            if (w.testBit(2)) {
                w = w.add(L.shiftLeft(2));
            }
        }
        passwordScalar = w;

        Point mask = scalarMult(role == Role.ALICE ? POINT_M : POINT_N, passwordScalar);
        Point pStar = add(pub, mask);
        myMsg = encodePoint(pStar);
        state = 1;
        return myMsg.clone();
    }

    byte[] processMsg(byte[] theirMsg) {
        if (state != 1 || theirMsg == null || theirMsg.length != MSG_SIZE) {
            return null;
        }
        Point qStar = decodePoint(theirMsg);
        if (qStar == null) {
            return null;
        }
        Point peersMask = scalarMult(role == Role.ALICE ? POINT_N : POINT_M, passwordScalar);
        Point q = add(qStar, negate(peersMask));
        Point dh = scalarMult(q, privateKey);
        byte[] dhEncoded = encodePoint(dh);

        MessageDigest sha = newSha512();
        if (role == Role.ALICE) {
            updateWithLengthPrefix(sha, myName);
            updateWithLengthPrefix(sha, theirName);
            updateWithLengthPrefix(sha, myMsg);
            updateWithLengthPrefix(sha, theirMsg);
        } else {
            updateWithLengthPrefix(sha, theirName);
            updateWithLengthPrefix(sha, myName);
            updateWithLengthPrefix(sha, theirMsg);
            updateWithLengthPrefix(sha, myMsg);
        }
        updateWithLengthPrefix(sha, dhEncoded);
        updateWithLengthPrefix(sha, passwordHash);

        state = 2;
        return sha.digest();
    }

    static byte[] deriveAdbAesKey(byte[] spake2KeyMaterial) {
        return hkdfSha256(spake2KeyMaterial, null, HKDF_INFO, 16);
    }

    static byte[] hkdfSha256(byte[] ikm, byte[] salt, byte[] info, int outLen) {
        if (outLen <= 0 || outLen > 255 * 32) {
            throw new IllegalArgumentException("hkdf length");
        }
        try {
            byte[] actualSalt = (salt == null || salt.length == 0) ? new byte[32] : salt;
            Mac extract = Mac.getInstance("HmacSHA256");
            extract.init(new SecretKeySpec(actualSalt, "HmacSHA256"));
            byte[] prk = extract.doFinal(ikm);

            byte[] out = new byte[outLen];
            byte[] previous = new byte[0];
            int offset = 0;
            int counter = 1;
            while (offset < outLen) {
                Mac expand = Mac.getInstance("HmacSHA256");
                expand.init(new SecretKeySpec(prk, "HmacSHA256"));
                expand.update(previous);
                if (info != null) {
                    expand.update(info);
                }
                expand.update((byte) counter);
                previous = expand.doFinal();
                int take = Math.min(previous.length, outLen - offset);
                System.arraycopy(previous, 0, out, offset, take);
                offset += take;
                counter++;
            }
            return out;
        } catch (GeneralSecurityException error) {
            throw new IllegalStateException(error);
        }
    }

    static final class PairingCipher {
        private final LocalAdbSpake2 spake2;
        private final byte[] ourMsg;
        private SecretKeySpec aesKey;
        private long encSeq;
        private long decSeq;

        PairingCipher(Role role, byte[] password) {
            this(role, password, null);
        }

        PairingCipher(Role role, byte[] password, byte[] random64) {
            byte[] mine = role == Role.ALICE ? ADB_CLIENT_NAME : ADB_SERVER_NAME;
            byte[] theirs = role == Role.ALICE ? ADB_SERVER_NAME : ADB_CLIENT_NAME;
            this.spake2 = new LocalAdbSpake2(role, mine, theirs);
            this.ourMsg = random64 == null ? spake2.generateMsg(password) : spake2.generateMsg(password, random64);
        }

        byte[] ourMessage() {
            return ourMsg.clone();
        }

        boolean initCipher(byte[] theirMessage) {
            byte[] keyMaterial = spake2.processMsg(theirMessage);
            if (keyMaterial == null) {
                return false;
            }
            byte[] rawKey = deriveAdbAesKey(keyMaterial);
            aesKey = new SecretKeySpec(rawKey, "AES");
            Arrays.fill(keyMaterial, (byte) 0);
            Arrays.fill(rawKey, (byte) 0);
            return true;
        }

        byte[] encrypt(byte[] plaintext) {
            if (aesKey == null) {
                throw new IllegalStateException("cipher not initialized");
            }
            try {
                Cipher cipher = Cipher.getInstance("AES/GCM/NoPadding");
                cipher.init(Cipher.ENCRYPT_MODE, aesKey, new GCMParameterSpec(GCM_TAG_BITS, nonce(encSeq)));
                byte[] out = cipher.doFinal(plaintext);
                encSeq++;
                return out;
            } catch (GeneralSecurityException error) {
                throw new IllegalStateException(error);
            }
        }

        byte[] decrypt(byte[] ciphertext) {
            if (aesKey == null) {
                throw new IllegalStateException("cipher not initialized");
            }
            try {
                Cipher cipher = Cipher.getInstance("AES/GCM/NoPadding");
                cipher.init(Cipher.DECRYPT_MODE, aesKey, new GCMParameterSpec(GCM_TAG_BITS, nonce(decSeq)));
                byte[] out = cipher.doFinal(ciphertext);
                decSeq++;
                return out;
            } catch (GeneralSecurityException error) {
                return null;
            }
        }

        private static byte[] nonce(long seq) {
            ByteBuffer buffer = ByteBuffer.allocate(GCM_NONCE_LEN).order(ByteOrder.LITTLE_ENDIAN);
            buffer.putLong(seq);
            buffer.putInt(0);
            return buffer.array();
        }
    }

    static final class Point {
        final BigInteger x;
        final BigInteger y;
        final BigInteger z;
        final BigInteger t;

        Point(BigInteger x, BigInteger y, BigInteger z, BigInteger t) {
            this.x = x;
            this.y = y;
            this.z = z;
            this.t = t;
        }
    }

    private static Point affinePoint(BigInteger x, BigInteger y) {
        BigInteger xm = x.mod(P);
        BigInteger ym = y.mod(P);
        return new Point(xm, ym, BigInteger.ONE, xm.multiply(ym).mod(P));
    }

    static Point add(Point p1, Point p2) {
        BigInteger a = p1.y.subtract(p1.x).multiply(p2.y.subtract(p2.x)).mod(P);
        BigInteger b = p1.y.add(p1.x).multiply(p2.y.add(p2.x)).mod(P);
        BigInteger c = p1.t.multiply(D2).mod(P).multiply(p2.t).mod(P);
        BigInteger d = p1.z.shiftLeft(1).multiply(p2.z).mod(P);
        BigInteger e = b.subtract(a).mod(P);
        BigInteger f = d.subtract(c).mod(P);
        BigInteger g = d.add(c).mod(P);
        BigInteger h = b.add(a).mod(P);
        return new Point(
                e.multiply(f).mod(P),
                g.multiply(h).mod(P),
                f.multiply(g).mod(P),
                e.multiply(h).mod(P));
    }

    static Point negate(Point p) {
        return new Point(P.subtract(p.x).mod(P), p.y, p.z, P.subtract(p.t).mod(P));
    }

    static Point scalarMult(Point base, BigInteger scalar) {
        Point acc = IDENTITY;
        Point cur = base;
        int bits = Math.max(256, scalar.bitLength());
        for (int i = 0; i < bits; i++) {
            if (scalar.testBit(i)) {
                acc = add(acc, cur);
            }
            cur = add(cur, cur);
        }
        return acc;
    }

    static byte[] encodePoint(Point p) {
        BigInteger zInv = p.z.modInverse(P);
        BigInteger x = p.x.multiply(zInv).mod(P);
        BigInteger y = p.y.multiply(zInv).mod(P);
        byte[] out = encodeLittleEndian(y, 32);
        if (x.testBit(0)) {
            out[31] |= (byte) 0x80;
        }
        return out;
    }

    static Point decodePoint(byte[] encoded) {
        if (encoded == null || encoded.length != 32) {
            return null;
        }
        byte[] copy = encoded.clone();
        boolean xSign = (copy[31] & 0x80) != 0;
        copy[31] &= 0x7f;
        BigInteger y = fromLittleEndian(copy);
        if (y.compareTo(P) >= 0) {
            return null;
        }
        BigInteger y2 = y.multiply(y).mod(P);
        BigInteger u = y2.subtract(BigInteger.ONE).mod(P);
        BigInteger v = D.multiply(y2).add(BigInteger.ONE).mod(P);
        if (v.signum() == 0) {
            return null;
        }
        BigInteger x2 = u.multiply(v.modInverse(P)).mod(P);
        BigInteger x = x2.modPow(EXP_P3_8, P);
        if (!x.multiply(x).mod(P).equals(x2)) {
            x = x.multiply(SQRT_M1).mod(P);
            if (!x.multiply(x).mod(P).equals(x2)) {
                return null;
            }
        }
        if (x.signum() == 0 && xSign) {
            return null;
        }
        if (x.testBit(0) != xSign && x.signum() != 0) {
            x = P.subtract(x);
        }
        return affinePoint(x, y);
    }

    static BigInteger fromLittleEndian(byte[] bytes) {
        byte[] be = new byte[bytes.length + 1];
        for (int i = 0; i < bytes.length; i++) {
            be[bytes.length - i] = bytes[i];
        }
        return new BigInteger(1, be);
    }

    static byte[] encodeLittleEndian(BigInteger value, int length) {
        byte[] be = value.toByteArray();
        byte[] le = new byte[length];
        int src = be.length - 1;
        for (int i = 0; i < length && src >= 0; i++, src--) {
            le[i] = be[src];
        }
        return le;
    }

    private static void updateWithLengthPrefix(MessageDigest sha, byte[] data) {
        ByteBuffer len = ByteBuffer.allocate(8).order(ByteOrder.LITTLE_ENDIAN);
        len.putLong(data.length);
        sha.update(len.array());
        sha.update(data);
    }

    private static byte[] sha512(byte[] data) {
        MessageDigest sha = newSha512();
        sha.update(data);
        return sha.digest();
    }

    private static MessageDigest newSha512() {
        try {
            return MessageDigest.getInstance("SHA-512");
        } catch (GeneralSecurityException error) {
            throw new IllegalStateException(error);
        }
    }

    private static byte[] withNul(String text) {
        byte[] raw = text.getBytes(StandardCharsets.US_ASCII);
        byte[] out = Arrays.copyOf(raw, raw.length + 1);
        out[raw.length] = 0;
        return out;
    }
}
