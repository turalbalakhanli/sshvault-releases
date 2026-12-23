package az.sshvault.sshvault_mobile

import java.io.InputStream
import java.io.OutputStream
import java.net.InetAddress
import java.net.InetSocketAddress
import java.net.ServerSocket
import java.net.Socket
import java.net.UnknownHostException
import java.security.SecureRandom
import java.security.cert.X509Certificate
import javax.net.ssl.SSLContext
import javax.net.ssl.SSLSocket
import javax.net.ssl.X509TrustManager

/**
 * RDP transport for the embedded client: TCP connect, X.224 negotiation, then TLS with the Android
 * platform stack (accepts the server's self-signed certificate and older TLS versions/ciphers that many
 * Windows servers still use). The plaintext side is exposed on a one-shot 127.0.0.1 socket that the
 * Dart RDCleanPath proxy connects to.
 */
object RdpTls {
    private val trustAll = object : X509TrustManager {
        override fun checkClientTrusted(chain: Array<out X509Certificate>?, authType: String?) {}
        override fun checkServerTrusted(chain: Array<out X509Certificate>?, authType: String?) {}
        override fun getAcceptedIssuers(): Array<X509Certificate> = arrayOf()
    }

    private fun readFully(inp: InputStream, buf: ByteArray, off: Int, len: Int) {
        var n = 0
        while (n < len) {
            val r = inp.read(buf, off + n, len - n)
            if (r < 0) throw java.io.EOFException("server closed the connection")
            n += r
        }
    }

    /**
     * Blocking; call off the main thread. Returns a map for the method channel.
     * Windows' self-signed RDP certificates often lack the digitalSignature key usage that ECDHE and TLS 1.3
     * need (BoringSSL: KEY_USAGE_BIT_INCORRECT); then we reconnect using RSA key exchange only.
     */
    fun open(host: String, port: Int, pcb: ByteArray?, x224: ByteArray): Map<String, Any?> {
        val first = attempt(host, port, pcb, x224, false)
        val d = "${first["detail"] ?: ""}"
        if (first["error"] == "tls" && Regex("KEY_USAGE|NO_SHARED_CIPHER|HANDSHAKE_FAILURE|WRONG_VERSION|UNSUPPORTED_PROTOCOL|protocol", RegexOption.IGNORE_CASE).containsMatchIn(d)) {
            val second = attempt(host, port, pcb, x224, true)
            if (second["error"] == "tls") return mapOf("error" to "tls", "detail" to "$d\n(RSA rejimi: ${second["detail"]})")
            return second
        }
        return first
    }

    private fun attempt(host: String, port: Int, pcb: ByteArray?, x224: ByteArray, compat: Boolean): Map<String, Any?> {
        val raw = Socket()
        try {
            val addr = try { InetAddress.getByName(host) } catch (e: UnknownHostException) { return mapOf("error" to "dns", "detail" to (e.message ?: "")) }
            try { raw.connect(InetSocketAddress(addr, port), 15000) } catch (e: Exception) { raw.close(); return mapOf("error" to "connect", "detail" to (e.message ?: e.toString())) }
            raw.tcpNoDelay = true
            raw.soTimeout = 15000
            val out = raw.getOutputStream(); val inp = raw.getInputStream()
            if (pcb != null && pcb.isNotEmpty()) out.write(pcb)
            out.write(x224); out.flush()
            val head = ByteArray(4); readFully(inp, head, 0, 4)
            if (head[0].toInt() != 3) { raw.close(); return mapOf("error" to "negotiation", "detail" to "not TPKT") }
            val len = ((head[2].toInt() and 0xff) shl 8) or (head[3].toInt() and 0xff)
            val cc = ByteArray(len); System.arraycopy(head, 0, cc, 0, 4); readFully(inp, cc, 4, len - 4)
            if (len >= 19 && cc[11].toInt() == 3) { raw.close(); return mapOf("error" to "negfail", "confirm" to cc) }
            val proto = if (len >= 19 && cc[11].toInt() == 2) (cc[15].toInt() and 0xff) or ((cc[16].toInt() and 0xff) shl 8) else 0
            if (proto == 0) { raw.close(); return mapOf("error" to "rdpsec", "detail" to "Server yalnız köhnə \"RDP Security\" rejimini qəbul edir (TLS/NLA söndürülüb)") }
            val ctx = SSLContext.getInstance("TLS"); ctx.init(null, arrayOf(trustAll), SecureRandom())
            val ssl = ctx.socketFactory.createSocket(raw, host, port, true) as SSLSocket
            try {
                ssl.enabledProtocols = ssl.supportedProtocols.filter { it.startsWith("TLS") && !(compat && it == "TLSv1.3") }.toTypedArray()
                ssl.enabledCipherSuites = if (compat)
                    ssl.supportedCipherSuites.filter { (it.startsWith("TLS_RSA_WITH_") || it.startsWith("SSL_RSA_WITH_")) && !it.contains("NULL") && !it.contains("EXPORT") }.toTypedArray()
                else ssl.supportedCipherSuites.filter { !it.contains("NULL") && !it.contains("anon") && !it.contains("EXPORT") }.toTypedArray()
            } catch (_: Exception) {}
            try { ssl.startHandshake() } catch (e: Exception) { ssl.close(); return mapOf("error" to "tls", "detail" to (e.message ?: e.toString())) }
            ssl.soTimeout = 0
            val chain = try { ssl.session.peerCertificates.map { it.encoded } } catch (_: Exception) { emptyList<ByteArray>() }
            val server = ServerSocket(0, 1, InetAddress.getByName("127.0.0.1"))
            server.soTimeout = 15000
            Thread {
                try {
                    val local = server.accept(); server.close()
                    local.tcpNoDelay = true
                    pipe(ssl.inputStream, local.getOutputStream(), ssl, local)
                    pipe(local.getInputStream(), ssl.outputStream, ssl, local)
                } catch (_: Exception) { try { ssl.close() } catch (_: Exception) {}; try { server.close() } catch (_: Exception) {} }
            }.start()
            return mapOf("port" to server.localPort, "confirm" to cc, "chain" to chain, "serverAddr" to "${addr.hostAddress}:$port",
                "protocol" to ssl.session.protocol, "cipher" to ssl.session.cipherSuite)
        } catch (e: Exception) {
            try { raw.close() } catch (_: Exception) {}
            return mapOf("error" to "general", "detail" to (e.message ?: e.toString()))
        }
    }

    private fun pipe(from: InputStream, to: OutputStream, a: Socket, b: Socket) {
        Thread {
            val buf = ByteArray(65536)
            try {
                while (true) { val n = from.read(buf); if (n < 0) break; to.write(buf, 0, n); to.flush() }
            } catch (_: Exception) {}
            try { a.close() } catch (_: Exception) {}
            try { b.close() } catch (_: Exception) {}
        }.start()
    }
}
