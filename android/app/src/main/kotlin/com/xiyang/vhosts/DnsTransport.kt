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

enum class HostMatchType {
    EXACT,
    SUFFIX,
}

data class HostRuleConfig(
    val domain: String,
    val targetIp: String,
    val enabled: Boolean,
    val matchType: HostMatchType,
) {
    companion object {
        fun fromJson(json: JSONObject): HostRuleConfig = HostRuleConfig(
            domain = json.getString("domain"),
            targetIp = json.getString("targetIp"),
            enabled = json.getBoolean("enabled"),
            matchType = when (val value = json.getString("matchType")) {
                "exact" -> HostMatchType.EXACT
                "suffix" -> HostMatchType.SUFFIX
                else -> throw IllegalArgumentException("Invalid hosts match type: $value")
            },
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
    hostRules: List<HostRuleConfig> = emptyList(),
    private val networkProvider: () -> Network?,
    private val protect: ((DatagramSocket) -> Boolean)? = null,
    private val nanoTime: () -> Long = System::nanoTime,
) {
    private val random = SecureRandom()
    private val hosts = HostsIndex(hostRules)
    private val upstreamServers = listOf(profile.server.trim(), profile.secondaryServer.trim())
        .filter { it.isNotEmpty() }
    private val cache = object : LinkedHashMap<ByteBuffer, CacheEntry>(64, 0.75f, true) {
        override fun removeEldestEntry(eldest: MutableMap.MutableEntry<ByteBuffer, CacheEntry>?): Boolean =
            size > MAX_CACHE_ENTRIES
    }

    fun resolve(query: ByteArray): ByteArray {
        val parsed = DnsPacket.parseQuery(query)
            ?: return DnsPacket.formerr(query)

        hosts.lookup(parsed)?.let { return DnsPacket.hostResponse(query, parsed, it) }

        val cacheKey = DnsPacket.cacheKey(query, parsed)
        if (cacheKey != null) readCache(cacheKey, query)?.let { return it }

        val response = requestUpstream(query)
        if (cacheKey != null) writeCache(cacheKey, parsed, response)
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
        if (upstreamServers.isEmpty()) throw IOException("未配置 DNS 服务器")

        val perAttemptTimeout = profile.timeoutMs.coerceIn(300, 10000)
        val rounds = profile.retryCount.coerceIn(1, 5)
        val deadlineNanos = System.nanoTime() + perAttemptTimeout.toLong() * rounds * 1_000_000L
        var lastError: Exception? = null
        for (round in 0 until rounds) {
            for (server in upstreamServers) {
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
        if (server.contains("://") && !server.startsWith("dns://", ignoreCase = true)) {
            throw IOException("仅支持传统 DNS 服务器地址")
        }
        val endpoint = parseEndpoint(server)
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
        DnsPacket.parseIpAddress(host)?.let { return arrayOf(it) }
        val network = networkProvider() ?: throw IOException("没有可用的底层网络")
        return network.getAllByName(host)
    }

    private fun readCache(key: ByteBuffer, query: ByteArray): ByteArray? {
        val (entry, ageSeconds) = synchronized(cache) {
            val entry = cache[key] ?: return null
            val ageSeconds = (nanoTime() - entry.storedAtNanos) / 1_000_000_000L
            if (ageSeconds >= entry.policy.lifetimeSeconds) {
                cache.remove(key)
                return null
            }
            entry to ageSeconds
        }
        return entry.policy.replay(entry.response, query, ageSeconds)
    }

    private fun writeCache(key: ByteBuffer, query: DnsQuery, response: ByteArray) {
        val policy = DnsPacket.cachePolicy(response, query) ?: return
        val entry = CacheEntry(response.copyOf(), nanoTime(), policy)
        synchronized(cache) { cache[key] = entry }
    }

    private fun parseEndpoint(value: String): Endpoint {
        val input = value.removePrefix("dns://")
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
    private data class CacheEntry(
        val response: ByteArray,
        val storedAtNanos: Long,
        val policy: DnsPacket.CachePolicy,
    )

    companion object {
        private const val DEFAULT_PORT = 53
        private const val MAX_CACHE_ENTRIES = 256
    }
}

private const val CLASS_IN = 1

private class HostsIndex(rules: List<HostRuleConfig>) {
    private data class Key(val domain: String, val type: Int)
    private data class Match(val order: Int, val address: InetAddress)

    private val exact = mutableMapOf<Key, Match>()
    private val suffix = mutableMapOf<Key, Match>()

    init {
        rules.forEachIndexed { order, rule ->
            if (!rule.enabled) return@forEachIndexed
            val domain = rule.domain.trim().trimEnd('.').lowercase()
            if (domain.isEmpty()) return@forEachIndexed
            val address = DnsPacket.parseIpAddress(rule.targetIp) ?: return@forEachIndexed
            val type = if (address is Inet4Address) DnsPacket.TYPE_A else DnsPacket.TYPE_AAAA
            val index = if (rule.matchType == HostMatchType.EXACT) exact else suffix
            index.putIfAbsent(Key(domain, type), Match(order, address))
        }
    }

    fun lookup(query: DnsQuery): InetAddress? {
        if (query.qClass != CLASS_IN || (query.type != DnsPacket.TYPE_A && query.type != DnsPacket.TYPE_AAAA)) {
            return null
        }
        var best = exact[Key(query.name, query.type)]
        if (suffix.isEmpty()) return best?.address

        var start = 0
        while (true) {
            val match = suffix[Key(query.name.substring(start), query.type)]
            if (match != null && (best == null || match.order < best.order)) best = match
            val dot = query.name.indexOf('.', start)
            if (dot < 0) return best?.address
            start = dot + 1
        }
    }
}

object DnsPacket {
    const val TYPE_A = 1
    const val TYPE_AAAA = 28
    private const val TYPE_OPT = 41
    private const val TYPE_SOA = 6
    private const val TYPE_SIG = 24
    private const val TYPE_TKEY = 249
    private const val TYPE_TSIG = 250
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

    internal fun hostResponse(query: ByteArray, parsed: DnsQuery, address: InetAddress): ByteArray {
        val ip = address.address
        return ByteBuffer.allocate(parsed.questionEnd + 12 + ip.size)
            .putShort(u16(query, 0).toShort())
            .putShort(((u16(query, 2) and 0x0100) or 0x8080).toShort())
            .putShort(1)
            .putShort(1)
            .putShort(0)
            .putShort(0)
            .put(query, 12, parsed.questionEnd - 12)
            .putShort(0xc00c.toShort())
            .putShort(parsed.type.toShort())
            .putShort(CLASS_IN.toShort())
            .putInt(60)
            .putShort(ip.size.toShort())
            .put(ip)
            .array()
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
        if (parsed == null) return header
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

    internal fun cacheKey(query: ByteArray, parsed: DnsQuery): ByteBuffer? {
        if (parsed.qClass != CLASS_IN || u16(query, 2) and 0x7800 != 0) return null
        if (u16(query, 6) != 0 || u16(query, 8) != 0) return null
        val simple = when (u16(query, 10)) {
            0 -> parsed.questionEnd == query.size
            1 -> hasEmptyOpt(query, parsed.questionEnd)
            else -> false
        }
        if (!simple) return null
        // Preserve question case, flags and EDNS parameters while ignoring transaction ID.
        return ByteBuffer.wrap(query.copyOfRange(2, query.size)).asReadOnlyBuffer()
    }

    internal fun cachePolicy(response: ByteArray, query: DnsQuery): CachePolicy? {
        if (!isResponse(response)) return null
        val flags = u16(response, 2)
        val rcode = flags and 0x000f
        if (flags and 0x7a00 != 0 || (rcode != 0 && rcode != 3)) return null
        val question = parseQuestion(response) ?: return null
        if (question.name != query.name || question.type != query.type || question.qClass != query.qClass) {
            return null
        }

        val answers = u16(response, 6)
        val authorityEnd = answers + u16(response, 8)
        val recordCount = authorityEnd + u16(response, 10)
        val negative = rcode == 3 || answers == 0
        var hasAuthoritySoa = false
        var offset = question.questionEnd
        var lifetime = MAX_CACHE_TTL_SECONDS.toLong()
        val records = mutableListOf<RecordTtl>()
        repeat(recordCount) { index ->
            val recordStart = offset
            val header = readName(response, offset)?.second ?: return null
            if (header + 10 > response.size) return null
            val type = u16(response, header)
            val rdata = header + 10
            offset = rdata + u16(response, header + 8)
            if (offset > response.size) return null
            if (type == TYPE_OPT) {
                if (index < authorityEnd || !hasEmptyOpt(response, recordStart)) return null
                return@repeat
            }
            if (type == TYPE_TSIG || type == TYPE_TKEY || type == TYPE_SIG) return null
            var ttl = u32(response, header + 4)
            if (index in answers until authorityEnd && type == TYPE_SOA &&
                u16(response, header + 2) == CLASS_IN
            ) {
                val primaryEnd = readName(response, rdata)?.second ?: return null
                val mailboxEnd = readName(response, primaryEnd)?.second ?: return null
                if (mailboxEnd + 20 != offset) return null
                ttl = minOf(ttl, u32(response, offset - 4))
                hasAuthoritySoa = true
            }
            if (ttl == 0L) return null
            records.add(RecordTtl(header + 4, ttl))
            lifetime = minOf(lifetime, ttl)
        }
        if (offset != response.size || records.isEmpty() || (negative && !hasAuthoritySoa)) return null
        return CachePolicy(lifetime, records)
    }

    private fun hasEmptyOpt(packet: ByteArray, offset: Int): Boolean =
        offset + 11 == packet.size && packet[offset] == 0.toByte() &&
            u16(packet, offset + 1) == TYPE_OPT && u16(packet, offset + 5) == 0 &&
            u16(packet, offset + 9) == 0

    internal data class RecordTtl(val offset: Int, val seconds: Long)

    internal class CachePolicy(val lifetimeSeconds: Long, private val records: List<RecordTtl>) {
        fun replay(response: ByteArray, query: ByteArray, ageSeconds: Long): ByteArray {
            val packet = ByteBuffer.wrap(response.copyOf())
            packet.putShort(0, u16(query, 0).toShort())
            for (record in records) {
                packet.putInt(record.offset, (record.seconds - ageSeconds).toInt())
            }
            return packet.array()
        }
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

    internal fun parseIpAddress(value: String): InetAddress? {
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
    private const val MAX_CACHE_TTL_SECONDS = 300
}