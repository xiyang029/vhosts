package com.xiyang.vhosts

import android.content.Context
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import java.io.ByteArrayOutputStream
import java.io.IOException
import java.net.DatagramPacket
import java.net.DatagramSocket
import java.net.Inet4Address
import java.net.Inet6Address
import java.net.InetAddress
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.security.SecureRandom
import org.json.JSONObject

internal fun Context.underlyingNetwork(): Network? {
    val connectivity = getSystemService(ConnectivityManager::class.java) ?: return null
    fun capabilitiesOf(candidate: Network): NetworkCapabilities? =
        connectivity.getNetworkCapabilities(candidate)

    fun isUsable(candidate: Network): Boolean {
        val capabilities = capabilitiesOf(candidate) ?: return false
        return capabilities.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET) &&
            !capabilities.hasTransport(NetworkCapabilities.TRANSPORT_VPN)
    }

    val active = connectivity.activeNetwork
    if (active != null && isUsable(active)) return active

    val candidates = connectivity.allNetworks.filter(::isUsable)
    return candidates.firstOrNull { network ->
        capabilitiesOf(network)?.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED) == true
    } ?: candidates.firstOrNull()
}

data class DnsProfileConfig(
    val server: String,
    val secondaryServer: String,
    val timeoutMs: Int,
    val retryCount: Int,
) {
    companion object {
        fun fromJson(json: JSONObject): DnsProfileConfig = DnsProfileConfig(
            server = json.getString("server"),
            secondaryServer = json.getString("secondaryServer"),
            timeoutMs = json.getInt("timeoutMs"),
            retryCount = json.getInt("retryCount"),
        )
    }
}

enum class HostMatchType(val value: String) {
    EXACT("exact"),
    SUFFIX("suffix");

    companion object {
        fun fromValue(value: String?): HostMatchType =
            entries.firstOrNull { it.value == value } ?: EXACT
    }
}

data class HostRuleConfig(
    val domain: String,
    val targetIp: String,
    val enabled: Boolean,
    val matchType: HostMatchType = HostMatchType.EXACT,
) {
    companion object {
        fun fromJson(json: JSONObject): HostRuleConfig = HostRuleConfig(
            domain = json.getString("domain"),
            targetIp = json.getString("targetIp"),
            enabled = json.getBoolean("enabled"),
            matchType = HostMatchType.fromValue(json.optString("matchType")),
        )
    }
}

data class DnsQuery(
    val name: String,
    val type: Int,
    val qClass: Int,
    val questionEnd: Int,
)

data class DnsTestResult(
    val success: Boolean,
    val latencyMs: Int?,
    val detail: String,
) {
    fun toMap(): Map<String, Any?> = mapOf(
        "success" to success,
        "latencyMs" to latencyMs,
        "detail" to detail,
    )
}

class DnsTransport(
    private val profile: DnsProfileConfig,
    private val hostRules: List<HostRuleConfig> = emptyList(),
    private val networkProvider: (() -> Network?)? = null,
    private val protect: ((DatagramSocket) -> Boolean)? = null,
) {
    private val random = SecureRandom()
    private val cache = object : LinkedHashMap<CacheKey, CacheEntry>(64, 0.75f, true) {
        override fun removeEldestEntry(eldest: MutableMap.MutableEntry<CacheKey, CacheEntry>?): Boolean =
            size > MAX_CACHE_ENTRIES
    }

    fun resolve(query: ByteArray): ByteArray {
        val parsed = DnsPacket.parseQuery(query)
            ?: return DnsPacket.formerr(query)

        for (rule in hostRules) {
            if (!rule.enabled) continue
            val domain = rule.domain.trim().trimEnd('.').lowercase()
            if (domain.isEmpty()) continue
            val matches = when (rule.matchType) {
                HostMatchType.EXACT -> parsed.name == domain
                HostMatchType.SUFFIX -> parsed.name == domain || parsed.name.endsWith(".$domain")
            }
            if (!matches) continue
            DnsPacket.hostResponse(query, parsed, rule.targetIp)?.let { return it }
        }

        val cacheKey = CacheKey(parsed.name, parsed.type)
        val cacheableQuery = parsed.qClass == CLASS_IN
        if (cacheableQuery) {
            readCache(cacheKey, query)?.let { return it }
        }

        val response = requestUpstream(query)
        if (cacheableQuery) writeCache(cacheKey, response)
        return response
    }

    fun test(): DnsTestResult {
        val query = DnsPacket.query("example.com", DnsPacket.TYPE_A, random.nextInt(65536))
        val startedAt = System.nanoTime()
        return try {
            val response = resolve(query)
            if (!DnsPacket.isSuccessfulResponse(response, query)) {
                DnsTestResult(false, null, "服务器返回了无效的 DNS 响应")
            } else {
                val elapsed = ((System.nanoTime() - startedAt) / 1_000_000L).toInt()
                DnsTestResult(true, elapsed, "查询 example.com 成功")
            }
        } catch (error: Exception) {
            DnsTestResult(false, null, readableError(error))
        }
    }

    private fun requestUpstream(query: ByteArray): ByteArray {
        val servers = buildList {
            profile.server.trim().takeIf { it.isNotEmpty() }?.let(::add)
            profile.secondaryServer.trim().takeIf { it.isNotEmpty() }?.let(::add)
        }
        if (servers.isEmpty()) throw IOException("未配置 DNS 服务器")

        val perAttemptTimeout = profile.timeoutMs.coerceIn(300, 10000)
        val rounds = profile.retryCount.coerceIn(1, 5)
        val deadlineNanos = System.nanoTime() + perAttemptTimeout.toLong() * rounds * 1_000_000L
        var lastError: Exception? = null
        for (round in 0 until rounds) {
            for (server in servers) {
                val remainingMs = ((deadlineNanos - System.nanoTime()) / 1_000_000L).toInt()
                if (remainingMs <= 0) break
                try {
                    return requestServer(server, query, minOf(perAttemptTimeout, remainingMs))
                } catch (error: Exception) {
                    lastError = error
                }
            }
            if (System.nanoTime() >= deadlineNanos) break
        }
        throw IOException(lastError?.message ?: "DNS 请求失败")
    }

    private fun requestServer(server: String, query: ByteArray, timeoutMs: Int): ByteArray {
        val target = server.trim()
        if (target.contains("://") && !target.startsWith("dns://", ignoreCase = true)) {
            throw IOException("仅支持传统 DNS 服务器地址")
        }
        val endpoint = parseEndpoint(target)
        val addresses = resolveAddresses(endpoint.host)
        var lastError: Exception? = null
        for (address in addresses) {
            try {
                DatagramSocket().use { socket ->
                    if (protect != null && !protect.invoke(socket)) {
                        throw IOException("无法保护上游 UDP 套接字")
                    }
                    socket.soTimeout = timeoutMs
                    socket.connect(address, endpoint.port)
                    socket.send(DatagramPacket(query, query.size))
                    val buffer = ByteArray(4096)
                    val response = DatagramPacket(buffer, buffer.size)
                    socket.receive(response)
                    val result = response.data.copyOf(response.length)
                    if (!DnsPacket.matchesQuery(result, query)) {
                        throw IOException("Plain DNS 服务器返回了无效的 DNS 响应")
                    }
                    return result
                }
            } catch (error: Exception) {
                lastError = error
            }
        }
        throw IOException(lastError?.message ?: "无法连接 Plain DNS 服务器")
    }

    private fun resolveAddresses(host: String): Array<InetAddress> {
        if (DnsPacket.isIpAddress(host)) {
            return arrayOf(InetAddress.getByName(host.trim('[', ']')))
        }
        if (networkProvider != null) {
            val network = networkProvider.invoke() ?: throw IOException("没有可用的底层网络")
            return network.getAllByName(host)
        }
        return InetAddress.getAllByName(host)
    }

    private fun readCache(key: CacheKey, query: ByteArray): ByteArray? {
        synchronized(cache) {
            val entry = cache[key] ?: return null
            if (entry.expiresAtMillis <= System.currentTimeMillis()) {
                cache.remove(key)
                return null
            }
            val response = entry.response.copyOf()
            response[0] = query[0]
            response[1] = query[1]
            return response
        }
    }

    private fun writeCache(key: CacheKey, response: ByteArray) {
        val ttlSeconds = DnsPacket.cacheTtlSeconds(response) ?: return
        val now = System.currentTimeMillis()
        synchronized(cache) {
            val iterator = cache.entries.iterator()
            while (iterator.hasNext()) {
                if (iterator.next().value.expiresAtMillis <= now) iterator.remove()
            }
            cache[key] = CacheEntry(
                response = response.copyOf(),
                expiresAtMillis = now + ttlSeconds * 1000L,
            )
        }
    }

    private fun parseEndpoint(value: String): Endpoint {
        var input = value.trim()
        if (input.startsWith("dns://")) input = input.substring(6)
        if (input.startsWith("[")) {
            val end = input.indexOf(']')
            if (end > 0) {
                val portText = input.substring(end + 1).removePrefix(":")
                val port = if (portText.isEmpty()) {
                    DEFAULT_PORT
                } else {
                    portText.toIntOrNull()?.also(::checkPort)
                        ?: throw IOException("端口必须是 1 到 65535 的数字")
                }
                return Endpoint(input.substring(1, end), port)
            }
        }
        val separator = input.lastIndexOf(':')
        return if (separator > 0 && input.indexOf(':') == separator) {
            Endpoint(
                input.substring(0, separator),
                input.substring(separator + 1).toIntOrNull()?.also(::checkPort)
                    ?: throw IOException("端口必须是 1 到 65535 的数字"),
            )
        } else {
            Endpoint(input, DEFAULT_PORT)
        }
    }

    private fun checkPort(port: Int) {
        if (port !in 1..65535) throw IOException("端口必须是 1 到 65535")
    }

    private fun readableError(error: Exception): String {
        val message = error.message?.takeIf { it.isNotBlank() } ?: error.javaClass.simpleName
        return if (message.contains("timed out", true)) {
            "请求超时，请检查网络或服务器地址"
        } else {
            message
        }
    }

    private data class Endpoint(val host: String, val port: Int)
    private data class CacheKey(val name: String, val type: Int)
    private data class CacheEntry(val response: ByteArray, val expiresAtMillis: Long)

    companion object {
        private const val DEFAULT_PORT = 53
        private const val MAX_CACHE_ENTRIES = 256
        private const val CLASS_IN = 1
    }
}

object DnsPacket {
    const val TYPE_A = 1
    const val TYPE_AAAA = 28
    private const val TYPE_OPT = 41
    private const val MAX_NAME_JUMPS = 32

    fun query(name: String, type: Int, id: Int): ByteArray {
        val output = ByteArrayOutputStream()
        val header = ByteBuffer.allocate(12).order(ByteOrder.BIG_ENDIAN)
        header.putShort(id.toShort())
        header.putShort(0x0100.toShort())
        header.putShort(1)
        header.putShort(0)
        header.putShort(0)
        header.putShort(0)
        output.write(header.array())
        name.trim('.').split('.').forEach { label ->
            val bytes = label.toByteArray(Charsets.US_ASCII)
            output.write(bytes.size)
            output.write(bytes)
        }
        output.write(0)
        output.write(ByteBuffer.allocate(4).order(ByteOrder.BIG_ENDIAN).putShort(type.toShort()).putShort(1).array())
        return output.toByteArray()
    }

    fun parseQuery(data: ByteArray): DnsQuery? {
        if (data.size < 12 || (u16(data, 2) and 0x8000) != 0) return null
        return parseQuestion(data)
    }

    private fun parseQuestion(data: ByteArray): DnsQuery? {
        if (data.size < 17 || u16(data, 4) != 1) return null
        val nameResult = readName(data, 12) ?: return null
        val typeOffset = nameResult.second
        if (typeOffset + 4 > data.size) return null
        return DnsQuery(
            name = nameResult.first,
            type = u16(data, typeOffset),
            qClass = u16(data, typeOffset + 2),
            questionEnd = typeOffset + 4,
        )
    }

    fun isResponse(data: ByteArray): Boolean = data.size >= 12 && (u16(data, 2) and 0x8000) != 0

    fun matchesQuery(data: ByteArray, query: ByteArray): Boolean {
        return isResponse(data) &&
            query.size >= 2 &&
            data[0] == query[0] &&
            data[1] == query[1]
    }

    fun isSuccessfulResponse(data: ByteArray, query: ByteArray): Boolean {
        return matchesQuery(data, query) && (u16(data, 2) and 0x000f) == 0
    }

    fun hostResponse(query: ByteArray, parsed: DnsQuery, targetIp: String): ByteArray? {
        val address = parseIpAddress(targetIp) ?: return null
        when (parsed.type) {
            TYPE_A -> if (address !is Inet4Address) return null
            TYPE_AAAA -> if (address !is Inet6Address) return null
            else -> return null
        }
        return answerResponse(query, parsed, listOf(address))
    }

    fun formerr(query: ByteArray): ByteArray = errorHeader(query, 1)

    fun servfail(query: ByteArray): ByteArray {
        val parsed = parseQuestion(query) ?: return errorHeader(query, 2)
        val question = query.copyOfRange(12, parsed.questionEnd)
        val header = query.copyOf(12)
        setResponseHeader(header, query, rcode = 2, questionCount = 1)
        return header + question
    }

    private fun errorHeader(query: ByteArray, rcode: Int): ByteArray {
        if (query.size < 12) return ByteArray(0)
        val header = query.copyOf(12)
        setResponseHeader(header, query, rcode = rcode, questionCount = 0)
        return header
    }

    private fun setResponseHeader(header: ByteArray, query: ByteArray, rcode: Int, questionCount: Int) {
        val flags = ((u16(query, 2) and 0x7900) or 0x8000 or (rcode and 0x0f))
        putU16(header, 2, flags)
        putU16(header, 4, questionCount)
        putU16(header, 6, 0)
        putU16(header, 8, 0)
        putU16(header, 10, 0)
    }

    fun truncateForUdp(response: ByteArray, query: ByteArray, maxBytes: Int): ByteArray {
        if (response.size <= maxBytes) return response
        val header = response.copyOf(12)
        header[2] = (header[2].toInt() or 0x02).toByte()
        putU16(header, 4, 0)
        putU16(header, 6, 0)
        putU16(header, 8, 0)
        putU16(header, 10, 0)
        val parsed = parseQuestion(query)
        if (parsed == null || parsed.questionEnd > query.size) return header
        val question = query.copyOfRange(12, parsed.questionEnd)
        if (12 + question.size > maxBytes) return header
        putU16(header, 4, 1)
        return header + question
    }

    fun udpResponseLimit(query: ByteArray, isIpv6: Boolean): Int {
        val mtuPayload = if (isIpv6) IPV6_UDP_PAYLOAD_LIMIT else IPV4_UDP_PAYLOAD_LIMIT
        val ednsLimit = ednsUdpSize(query) ?: DEFAULT_UDP_PAYLOAD_LIMIT
        return minOf(mtuPayload, ednsLimit)
    }

    fun cacheTtlSeconds(response: ByteArray): Int? {
        if (!isResponse(response)) return null
        val flags = u16(response, 2)
        val rcode = flags and 0x000f
        if (rcode != 0 && rcode != 3) return null
        var offset = 12
        val questionCount = u16(response, 4)
        repeat(questionCount) {
            val nextOffset = readName(response, offset)?.second ?: return null
            if (nextOffset + 4 > response.size) return null
            offset = nextOffset + 4
        }
        val answerCount = u16(response, 6)
        var minTtl: Long? = null
        repeat(answerCount) {
            val nextOffset = readName(response, offset)?.second ?: return null
            if (nextOffset + 10 > response.size) return null
            val ttl = u32(response, nextOffset + 4)
            minTtl = if (minTtl == null) ttl else minOf(minTtl, ttl)
            val rdLength = u16(response, nextOffset + 8)
            offset = nextOffset + 10 + rdLength
            if (offset > response.size) return null
        }
        val ttl = minTtl ?: DEFAULT_NEGATIVE_CACHE_TTL_SECONDS.toLong()
        if (ttl <= 0L) return null
        return ttl.coerceAtMost(MAX_CACHE_TTL_SECONDS.toLong()).toInt()
    }

    private fun ednsUdpSize(query: ByteArray): Int? {
        if (query.size < 12) return null
        var offset = 12
        val questionCount = u16(query, 4)
        val recordCount = u16(query, 6) + u16(query, 8) + u16(query, 10)
        repeat(questionCount) {
            val nextOffset = readName(query, offset)?.second ?: return null
            if (nextOffset + 4 > query.size) return null
            offset = nextOffset + 4
        }
        repeat(recordCount) {
            val nextOffset = readName(query, offset)?.second ?: return null
            if (nextOffset + 10 > query.size) return null
            val type = u16(query, nextOffset)
            val udpSize = u16(query, nextOffset + 2)
            val rdLength = u16(query, nextOffset + 8)
            if (type == TYPE_OPT) return udpSize.coerceIn(512, 4096)
            offset = nextOffset + 10 + rdLength
            if (offset > query.size) return null
        }
        return null
    }

    private fun answerResponse(query: ByteArray, parsed: DnsQuery, addresses: List<InetAddress>): ByteArray {
        val question = query.copyOfRange(12, parsed.questionEnd)
        val output = ByteArrayOutputStream()
        val flags = ((u16(query, 2) and 0x0100) or 0x8080).toShort()
        output.write(
            ByteBuffer.allocate(12).order(ByteOrder.BIG_ENDIAN)
                .putShort(ByteBuffer.wrap(query).order(ByteOrder.BIG_ENDIAN).short)
                .putShort(flags)
                .putShort(1)
                .putShort(addresses.size.toShort())
                .putShort(0)
                .putShort(0).array(),
        )
        output.write(question)
        addresses.forEach { address ->
            output.write(byteArrayOf(0xc0.toByte(), 0x0c))
            output.write(
                ByteBuffer.allocate(10).order(ByteOrder.BIG_ENDIAN)
                    .putShort(if (address.address.size == 4) TYPE_A.toShort() else TYPE_AAAA.toShort())
                    .putShort(1)
                    .putInt(60)
                    .putShort(address.address.size.toShort()).array(),
            )
            output.write(address.address)
        }
        return output.toByteArray()
    }

    fun isIpAddress(value: String): Boolean = parseIpAddress(value) != null

    private fun parseIpAddress(value: String): InetAddress? {
        val normalized = value.trim().removePrefix("[").removeSuffix("]")
        if (normalized.isEmpty()) return null
        val isIpv4 = normalized.count { it == '.' } == 3 &&
            normalized.all { it.isDigit() || it == '.' }
        val isIpv6 = normalized.contains(':') &&
            normalized.all { ch ->
                ch.isDigit() || ch == ':' || ch == '.' || ch.lowercaseChar() in 'a'..'f'
            }
        if (!isIpv4 && !isIpv6) return null
        return try {
            val address = InetAddress.getByName(normalized)
            if (isIpv4 && address !is Inet4Address) return null
            if (isIpv6 && address !is Inet6Address) return null
            address
        } catch (_: Exception) {
            null
        }
    }

    private fun readName(data: ByteArray, start: Int): Pair<String, Int>? {
        if (start < 0 || start >= data.size) return null
        val visited = mutableSetOf<Int>()
        val labels = mutableListOf<String>()
        var offset = start
        var endOffset: Int? = null
        var steps = 0
        while (offset < data.size && steps++ < MAX_NAME_JUMPS) {
            if (!visited.add(offset)) return null
            val length = data[offset].toInt() and 0xff
            if (length == 0) {
                offset++
                if (labels.isEmpty()) labels.add("")
                val end = endOffset ?: offset
                return labels.joinToString(".").lowercase() to end
            }
            if ((length and 0xc0) == 0xc0) {
                if (offset + 1 >= data.size) return null
                val pointer = ((length and 0x3f) shl 8) or (data[offset + 1].toInt() and 0xff)
                if (pointer !in data.indices) return null
                if (endOffset == null) endOffset = offset + 2
                offset = pointer
                continue
            }
            if (length > 63 || offset + 1 + length > data.size) return null
            labels.add(String(data, offset + 1, length, Charsets.US_ASCII))
            offset += length + 1
        }
        return null
    }

    private fun u16(data: ByteArray, offset: Int): Int =
        ((data[offset].toInt() and 0xff) shl 8) or (data[offset + 1].toInt() and 0xff)

    private fun u32(data: ByteArray, offset: Int): Long =
        (u16(data, offset).toLong() shl 16) or u16(data, offset + 2).toLong()

    private fun putU16(data: ByteArray, offset: Int, value: Int) {
        data[offset] = (value ushr 8).toByte()
        data[offset + 1] = value.toByte()
    }

    private const val IPV4_UDP_PAYLOAD_LIMIT = 1472
    private const val IPV6_UDP_PAYLOAD_LIMIT = 1452
    private const val DEFAULT_UDP_PAYLOAD_LIMIT = 512
    private const val DEFAULT_NEGATIVE_CACHE_TTL_SECONDS = 30
    private const val MAX_CACHE_TTL_SECONDS = 300
}