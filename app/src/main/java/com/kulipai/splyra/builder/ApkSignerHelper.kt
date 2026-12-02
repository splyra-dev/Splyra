package com.kulipai.splyra.builder

import android.content.Context
import com.android.apksig.ApkSigner
import com.android.apksig.ApkVerifier
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream
import java.math.BigInteger
import java.security.KeyPairGenerator
import java.security.KeyStore
import java.security.PrivateKey
import java.security.SecureRandom
import java.security.Signature
import java.security.cert.CertificateFactory
import java.security.cert.X509Certificate
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.TimeZone

internal object ApkSignerHelper {
    private const val LOCAL_KEY_ALIAS = "splyra-local"
    private val LOCAL_PASS = "splyra".toCharArray()

    data class SigningIdentity(
        val privateKey: PrivateKey,
        val certificates: List<X509Certificate>,
    )

    fun ensureLocalSigningIdentity(context: Context): SigningIdentity {
        val dir = File(context.filesDir, "signing").apply { mkdirs() }
        val p12File = File(dir, "splyra_local.p12")

        if (p12File.isFile) {
            runCatching {
                loadFromKeystore(p12File, "PKCS12", LOCAL_PASS, LOCAL_KEY_ALIAS, LOCAL_PASS)
            }.getOrNull()?.let { return it }
            p12File.delete()
        }

        val kpg = KeyPairGenerator.getInstance("RSA")
        kpg.initialize(2048, SecureRandom())
        val pair = kpg.generateKeyPair()
        val cert = createSelfSignedCertificate(pair.public.encoded, pair.private)

        val ks = KeyStore.getInstance("PKCS12")
        ks.load(null, null)
        ks.setKeyEntry(LOCAL_KEY_ALIAS, pair.private, LOCAL_PASS, arrayOf(cert))
        FileOutputStream(p12File).use { fos ->
            ks.store(fos, LOCAL_PASS)
        }
        return SigningIdentity(pair.private, listOf(cert))
    }

    fun loadFromKeystore(
        keystoreFile: File,
        storeType: String = "PKCS12",
        storePassword: CharArray,
        alias: String,
        keyPassword: CharArray = storePassword,
    ): SigningIdentity {
        val ks = KeyStore.getInstance(storeType)
        FileInputStream(keystoreFile).use { fis ->
            ks.load(fis, storePassword)
        }
        val key = ks.getKey(alias, keyPassword) as? PrivateKey
            ?: error("Key alias '$alias' not found")
        val chain = ks.getCertificateChain(alias)
            ?.mapNotNull { it as? X509Certificate }
            ?.takeIf { it.isNotEmpty() }
            ?: listOfNotNull(ks.getCertificate(alias) as? X509Certificate)
        require(chain.isNotEmpty()) { "Certificate chain empty for alias '$alias'" }
        return SigningIdentity(key, chain)
    }

    fun signAndVerifyApk(
        inputAlignedApk: File,
        outputSignedApk: File,
        identity: SigningIdentity,
    ) {
        val signerConfig = ApkSigner.SignerConfig.Builder(
            "Splyra",
            identity.privateKey,
            identity.certificates,
        ).build()

        ApkSigner.Builder(listOf(signerConfig))
            .setInputApk(inputAlignedApk)
            .setOutputApk(outputSignedApk)
            .setMinSdkVersion(26)
            .setV1SigningEnabled(true)
            .setV2SigningEnabled(true)
            .setV3SigningEnabled(true)
            .setAlignmentPreserved(true)
            .setLibraryPageAlignmentBytes(16384)
            .build()
            .sign()

        val verification = ApkVerifier.Builder(outputSignedApk).build().verify()
        if (!verification.isVerified) {
            val reasons = verification.errors.joinToString("; ") { it.toString() }
            error("APK signature verification failed: $reasons")
        }
    }

    private fun createSelfSignedCertificate(
        spkiEncoded: ByteArray,
        privateKey: PrivateKey,
    ): X509Certificate {
        val nowMs = System.currentTimeMillis()
        val notBefore = Date(nowMs - 24L * 3600L * 1000L)
        val notAfter = Date(nowMs + 25L * 365L * 24L * 3600L * 1000L)
        val serial = BigInteger(63, SecureRandom()).abs().max(BigInteger.ONE)

        // OID 1.2.840.113549.1.1.11 (sha256WithRSAEncryption) + NULL
        val sigAlgId = derSequence(
            derOid(intArrayOf(1, 2, 840, 113549, 1, 1, 11)),
            byteArrayOf(0x05, 0x00),
        )
        val name = derSequence(
            derSet(
                derSequence(
                    derOid(intArrayOf(2, 5, 4, 3)), // CN
                    derUtf8String("Splyra Local"),
                ),
            ),
            derSet(
                derSequence(
                    derOid(intArrayOf(2, 5, 4, 10)), // O
                    derUtf8String("Splyra"),
                ),
            ),
        )
        val validity = derSequence(
            derTime(notBefore),
            derTime(notAfter),
        )
        val versionExt = byteArrayOf(0xA0.toByte(), 0x03, 0x02, 0x01, 0x02) // [0] INTEGER 2 (v3)
        val basicConstraintsExt = derSequence(
            derOid(intArrayOf(2, 5, 29, 19)),
            derOctetString(derSequence()),
        )
        val extensions = derTagged(0xA3, derSequence(basicConstraintsExt))

        val tbs = derSequence(
            versionExt,
            derInteger(serial),
            sigAlgId,
            name,
            validity,
            name,
            spkiEncoded,
            extensions,
        )

        val sigBytes = Signature.getInstance("SHA256withRSA").run {
            initSign(privateKey)
            update(tbs)
            sign()
        }
        val certDer = derSequence(
            tbs,
            sigAlgId,
            derBitString(sigBytes),
        )
        val cf = CertificateFactory.getInstance("X.509")
        return cf.generateCertificate(ByteArrayInputStream(certDer)) as X509Certificate
    }

    private fun derTag(tag: Int, content: ByteArray): ByteArray {
        val len = content.size
        val header = ByteArrayOutputStream()
        header.write(tag)
        when {
            len < 128 -> header.write(len)
            else -> {
                val lenBytes = mutableListOf<Int>()
                var v = len
                while (v > 0) {
                    lenBytes.add(0, v and 0xFF)
                    v = v ushr 8
                }
                header.write(0x80 or lenBytes.size)
                lenBytes.forEach { header.write(it) }
            }
        }
        header.write(content)
        return header.toByteArray()
    }

    private fun derSequence(vararg parts: ByteArray): ByteArray {
        val body = ByteArrayOutputStream()
        for (p in parts) body.write(p)
        return derTag(0x30, body.toByteArray())
    }

    private fun derSet(vararg parts: ByteArray): ByteArray {
        val body = ByteArrayOutputStream()
        for (p in parts) body.write(p)
        return derTag(0x31, body.toByteArray())
    }

    private fun derTagged(tag: Int, inner: ByteArray): ByteArray = derTag(tag, inner)

    private fun derInteger(value: BigInteger): ByteArray = derTag(0x02, value.toByteArray())

    private fun derBitString(bytes: ByteArray): ByteArray {
        val body = ByteArray(bytes.size + 1)
        body[0] = 0
        System.arraycopy(bytes, 0, body, 1, bytes.size)
        return derTag(0x03, body)
    }

    private fun derOctetString(bytes: ByteArray): ByteArray = derTag(0x04, bytes)

    private fun derUtf8String(text: String): ByteArray = derTag(0x0C, text.toByteArray(Charsets.UTF_8))

    private fun derOid(arc: IntArray): ByteArray {
        require(arc.size >= 2)
        val out = ByteArrayOutputStream()
        out.write(arc[0] * 40 + arc[1])
        for (i in 2 until arc.size) {
            var v = arc[i]
            val chunks = mutableListOf<Int>()
            chunks.add(v and 0x7F)
            v = v ushr 7
            while (v > 0) {
                chunks.add(0, (v and 0x7F) or 0x80)
                v = v ushr 7
            }
            chunks.forEach { out.write(it) }
        }
        return derTag(0x06, out.toByteArray())
    }

    private fun derTime(date: Date): ByteArray {
        val utcTz = TimeZone.getTimeZone("UTC")
        val yearFmt = SimpleDateFormat("yyyy", Locale.US).apply { timeZone = utcTz }
        val year = yearFmt.format(date).toInt()
        return if (year in 1950..2049) {
            val fmt = SimpleDateFormat("yyMMddHHmmss'Z'", Locale.US).apply { timeZone = utcTz }
            derTag(0x17, fmt.format(date).toByteArray(Charsets.US_ASCII))
        } else {
            val fmt = SimpleDateFormat("yyyyMMddHHmmss'Z'", Locale.US).apply { timeZone = utcTz }
            derTag(0x18, fmt.format(date).toByteArray(Charsets.US_ASCII))
        }
    }
}
