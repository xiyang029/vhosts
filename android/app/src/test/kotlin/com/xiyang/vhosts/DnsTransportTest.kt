package com.xiyang.vhosts

import java.io.ByteArrayOutputStream
import java.net.DatagramPacket
import java.net.DatagramSocket
import java.net.InetAddress
import java.net.SocketException
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class DnsTransportTest {
    @Test
    fun queryRoundTrips() {
        val query = DnsPacket.query("Example.COM", DnsPacket.TYPE_A, 0x1234)
        val parsed = DnsPacket.parseQuery(query)

        assertNotNull(parsed)
        assertEquals("example.com", parsed!!.name)
        assertEquals(DnsPacket.TYPE_A, parsed.type)
        assertEquals(1, parsed.qClass)
        assertEquals(query.size, parsed.questionEnd)
    }

    @Test
    fun parseQueryRejectsResponseAndPointerLoop() {
        val responseHeader = header(flags = 0x8180)
        assertNull(DnsPacket.parseQuery(responseHeader + nameAndType()))

        val looped = header() + byteArrayOf(0xc0.toByte(), 0x0c, 0, 1, 0, 1)
        assertNull(DnsPacket.parseQuery(looped))
    }

    @Test
    fun malformedQueryReturnsFormerr() {
        val transport = transport()

        val result = transport.resolve(ByteArray(14))

        assertTrue(DnsPacket.isResponse(result))
        assertEquals(1, result[3].toInt() and 0x0f)
    }

    @Test
    fun hostsSuffixMatchesRootAndSubdomains() {
        val transport = transport(
            HostRuleConfig("example.com", "5.6.7.8", enabled = true, matchType = HostMatchType.SUFFIX),
        )
        val expected = InetAddress.getByName("5.6.7.8").address

        assertAnswer(transport, DnsPacket.query("example.com", DnsPacket.TYPE_A, 1), expected)
        assertAnswer(transport, DnsPacket.query("a.example.com", DnsPacket.TYPE_A, 2), expected)
        assertAnswer(transport, DnsPacket.query("a.b.example.com", DnsPacket.TYPE_A, 3), expected)
    }

    @Test
    fun hostsExactOnlyMatchesExactDomain() {
        val transport = transport(
            HostRuleConfig("example.com", "5.6.7.8", enabled = true, matchType = HostMatchType.EXACT),
        )

        assertAnswer(
            transport,
            DnsPacket.query("example.com", DnsPacket.TYPE_A, 1),
            InetAddress.getByName("5.6.7.8").address,
        )
        // 子域名不命中精准规则，会继续请求不可达的上游（127.0.0.1:1），因此解析失败。
        val subdomain = runCatching {
            transport.resolve(DnsPacket.query("a.example.com", DnsPacket.TYPE_A, 2))
        }
        assertTrue(subdomain.isFailure)
    }

    @Test
    fun hostsDualStackRulesDoNotShadowEachOther() {
        val transport = transport(
            HostRuleConfig("example.com", "1.2.3.4", enabled = true, matchType = HostMatchType.EXACT),
            HostRuleConfig("example.com", "2001:db8::1", enabled = true, matchType = HostMatchType.EXACT),
        )

        assertAnswer(
            transport,
            DnsPacket.query("example.com", DnsPacket.TYPE_A, 1),
            InetAddress.getByName("1.2.3.4").address,
        )
        assertAnswer(
            transport,
            DnsPacket.query("example.com", DnsPacket.TYPE_AAAA, 2),
            InetAddress.getByName("2001:db8::1").address,
        )
    }

    @Test
    fun hostsDisabledRuleIsIgnored() {
        val transport = transport(
            HostRuleConfig("example.com", "1.2.3.4", enabled = false, matchType = HostMatchType.EXACT),
            HostRuleConfig("example.com", "2001:db8::1", enabled = true, matchType = HostMatchType.SUFFIX),
        )

        assertAnswer(
            transport,
            DnsPacket.query("a.example.com", DnsPacket.TYPE_AAAA, 1),
            InetAddress.getByName("2001:db8::1").address,
        )
    }

    @Test
    fun responseValidationRequiresResponseBitAndMatchingId() {
        val query = DnsPacket.query("example.com", DnsPacket.TYPE_A, 0x2233)
        val ok = hostResponse(query)
        assertTrue(DnsPacket.matchesQuery(ok, query))
        assertTrue(DnsPacket.isSuccessfulResponse(ok, query))
        assertFalse(DnsPacket.matchesQuery(query, query))

        val otherId = DnsPacket.query("example.com", DnsPacket.TYPE_A, 0x2234)
        assertFalse(DnsPacket.matchesQuery(ok, otherId))
    }

    @Test
    fun truncateForUdpDropsAnswersAndSetsTcBit() {
        val query = DnsPacket.query("example.com", DnsPacket.TYPE_A, 7)
        val response = hostResponse(query)

        assertArrayEquals(response, DnsPacket.truncateForUdp(response, query, 512))

        val truncated = DnsPacket.truncateForUdp(response, query, 40)
        assertTrue(truncated.size <= 40)
        assertTrue((truncated[2].toInt() and 0x02) != 0)
        assertEquals(1, u16(truncated, 4))
        assertEquals(0, u16(truncated, 6))
        assertEquals(0, u16(truncated, 8))
        assertEquals(0, u16(truncated, 10))
        assertArrayEquals(question(query), truncated.copyOfRange(12, truncated.size))
    }

    @Test
    fun truncateForUdpFallsBackToHeaderWhenQuestionDoesNotFit() {
        val query = DnsPacket.query("example.com", DnsPacket.TYPE_A, 8)
        val response = hostResponse(query)

        val truncated = DnsPacket.truncateForUdp(response, query, 20)

        assertEquals(12, truncated.size)
        assertTrue((truncated[2].toInt() and 0x02) != 0)
        assertEquals(0, u16(truncated, 4))
        assertEquals(0, u16(truncated, 6))
    }

    @Test
    fun udpResponseLimitHonorsEdnsAndMtu() {
        val plain = DnsPacket.query("example.com", DnsPacket.TYPE_A, 1)
        assertEquals(512, DnsPacket.udpResponseLimit(plain, isIpv6 = false))

        val edns1232 = withEdnsSize(plain, 1232)
        assertEquals(1232, DnsPacket.udpResponseLimit(edns1232, isIpv6 = false))

        val edns4096 = withEdnsSize(plain, 4096)
        assertEquals(1472, DnsPacket.udpResponseLimit(edns4096, isIpv6 = false))
        assertEquals(1452, DnsPacket.udpResponseLimit(edns4096, isIpv6 = true))
    }

    @Test
    fun hostsKeepsListOrderAcrossExactAndSuffixEntries() {
        val exact = HostRuleConfig("a.example.com", "1.2.3.4", enabled = true, matchType = HostMatchType.EXACT)
        val suffix = HostRuleConfig(" EXAMPLE.COM. ", "5.6.7.8", enabled = true, matchType = HostMatchType.SUFFIX)
        val query = DnsPacket.query("a.example.com", DnsPacket.TYPE_A, 8)
        assertAnswer(transport(suffix, exact), query, InetAddress.getByName("5.6.7.8").address)
        assertAnswer(transport(exact, suffix), query, InetAddress.getByName("1.2.3.4").address)

        val shorter = suffix.copy(domain = "com", targetIp = "9.10.11.12")
        val moreSpecific = suffix.copy(domain = "a.example.com")
        assertAnswer(transport(shorter, moreSpecific), query, InetAddress.getByName("9.10.11.12").address)
    }

    @Test
    fun cacheAgesTtlAndExpiresWithoutMixingQueryFlags() {
        val requests = AtomicInteger()
        val loopback = InetAddress.getByName("127.0.0.1")
        DatagramSocket(0, loopback).use { socket ->
            val worker = Thread {
                try {
                    while (!socket.isClosed) {
                        val request = DatagramPacket(ByteArray(512), 512)
                        socket.receive(request)
                        requests.incrementAndGet()
                        val response = hostResponse(request.data.copyOf(request.length))
                        socket.send(DatagramPacket(response, response.size, request.socketAddress))
                    }
                } catch (error: SocketException) {
                    if (!socket.isClosed) throw error
                }
            }
            worker.isDaemon = true
            worker.start()

            var clock = 0L
            val transport = DnsTransport(
                profile = DnsProfileConfig("127.0.0.1:" + socket.localPort, "", 1500, 1),
                networkProvider = { null },
                nanoTime = { clock },
            )
            val first = DnsPacket.query("example.com", DnsPacket.TYPE_A, 1)
            assertEquals(60, ttl(transport.resolve(first)))
            clock = TimeUnit.SECONDS.toNanos(5)
            val next = DnsPacket.query("example.com", DnsPacket.TYPE_A, 2)
            val hit = transport.resolve(next)
            assertEquals(55, ttl(hit))
            assertEquals(2, u16(hit, 0))
            assertEquals(1, requests.get())

            val checkingDisabled = next.copyOf().apply { this[3] = 0x10 }
            assertEquals(60, ttl(transport.resolve(checkingDisabled)))
            assertEquals(60, ttl(transport.resolve(withEdnsSize(next, 1232))))
            assertEquals(3, requests.get())

            clock = TimeUnit.SECONDS.toNanos(60)
            assertEquals(60, ttl(transport.resolve(next)))
            assertEquals(4, requests.get())
        }
    }

    @Test
    fun cacheRejectsTruncatedMismatchedAndFailureResponses() {
        val query = DnsPacket.query("example.com", DnsPacket.TYPE_A, 1)
        val parsed = DnsPacket.parseQuery(query)!!
        val response = hostResponse(query)
        assertEquals(60L, DnsPacket.cachePolicy(response, parsed)?.lifetimeSeconds)
        assertNull(DnsPacket.cachePolicy(DnsPacket.servfail(query), parsed))
        assertNull(DnsPacket.cachePolicy(query, parsed))
        assertNull(DnsPacket.cachePolicy(response.copyOf(response.size - 1), parsed))
        assertNull(DnsPacket.cachePolicy(response, parsed.copy(name = "other.example")))
        response[2] = (response[2].toInt() or 2).toByte()
        assertNull(DnsPacket.cachePolicy(response, parsed))
    }

    @Test
    fun negativeCacheUsesSoaMinimumAndAgesItsTtl() {
        val query = DnsPacket.query("example.com", DnsPacket.TYPE_A, 1)
        val parsed = DnsPacket.parseQuery(query)!!
        val response = query.copyOf().apply { putU16(this, 2, 0x8183) }
        assertNull(DnsPacket.cachePolicy(response, parsed))
        putU16(response, 8, 1)
        val soa = ByteBuffer.allocate(36)
            .putShort(0xc00c.toShort())
            .putShort(6)
            .putShort(1)
            .putInt(180)
            .putShort(24)
            .putShort(0xc00c.toShort())
            .putShort(0xc00c.toShort())
            .putInt(1)
            .putInt(30)
            .putInt(30)
            .putInt(30)
            .putInt(45)
            .array()
        val complete = response + soa
        val policy = DnsPacket.cachePolicy(complete, parsed)!!
        assertEquals(45L, policy.lifetimeSeconds)
        assertEquals(40, ttl(policy.replay(complete, query, ageSeconds = 5)))
    }

    private fun hostResponse(query: ByteArray): ByteArray =
        DnsPacket.hostResponse(query, DnsPacket.parseQuery(query)!!, InetAddress.getByName("1.2.3.4"))

    private fun ttl(response: ByteArray): Int =
        ByteBuffer.wrap(response).getInt(DnsPacket.parseQuery(
            response.copyOf().apply { this[2] = 0 },
        )!!.questionEnd + 6)

    @Test
    fun ipv6ParserSkipsExtensionHeadersUsingFirstByteNextHeader() {
        val query = DnsPacket.query("example.com", DnsPacket.TYPE_A, 9)
        val packet = ipv6PacketWithExtensionHeaders(query)

        val request = IpPacketParser.parseDnsRequest(packet, packet.size)

        assertNotNull(request)
        assertTrue(request!!.isIpv6)
        assertEquals(5555, request.sourcePort)
        assertArrayEquals(query, request.query)

        putU16(packet, 40 + 16 + 2, 54)
        assertNull(IpPacketParser.parseDnsRequest(packet, packet.size))
    }

    @Test
    fun ipv6ParserDropsNonFirstFragmentAndMalformedHeaders() {
        val query = DnsPacket.query("example.com", DnsPacket.TYPE_A, 10)
        val fragmented = ipv6Packet(query, nextHeader = 44, extension = fragmentHeader(nextHeader = 17, offsetField = 0x0008))
        assertNull(IpPacketParser.parseDnsRequest(fragmented, fragmented.size))

        val firstFragment = ipv6Packet(query, nextHeader = 44, extension = fragmentHeader(nextHeader = 17, offsetField = 0x0001))
        assertNotNull(IpPacketParser.parseDnsRequest(firstFragment, firstFragment.size))

        val malformed = ipv6Packet(
            query,
            nextHeader = 0,
            extension = byteArrayOf(17, 0xff.toByte(), 0, 0, 0, 0, 0, 0),
        )
        assertNull(IpPacketParser.parseDnsRequest(malformed, malformed.size))
    }

    @Test
    fun ipv4ParserExtractsUdpDnsQuery() {
        val query = DnsPacket.query("example.com", DnsPacket.TYPE_A, 11)
        val packet = ipv4Packet(query)

        val request = IpPacketParser.parseDnsRequest(packet, packet.size)

        assertNotNull(request)
        assertFalse(request!!.isIpv6)
        assertEquals(5555, request.sourcePort)
        assertArrayEquals(InetAddress.getByName("10.0.0.1").address, request.destination)
        assertArrayEquals(query, request.query)

        putU16(packet, 20 + 2, 54)
        assertNull(IpPacketParser.parseDnsRequest(packet, packet.size))
    }

    private fun transport(vararg rules: HostRuleConfig): DnsTransport {
        return DnsTransport(
            profile = DnsProfileConfig("127.0.0.1:1", "", timeoutMs = 300, retryCount = 1),
            hostRules = rules.toList(),
            networkProvider = { null },
        )
    }

    private fun assertAnswer(transport: DnsTransport, query: ByteArray, expected: ByteArray) {
        val response = transport.resolve(query)
        assertTrue(DnsPacket.isSuccessfulResponse(response, query))
        assertEquals(1, u16(response, 6))
        assertArrayEquals(expected, response.copyOfRange(response.size - expected.size, response.size))
    }

    private fun header(flags: Int = 0x0100): ByteArray {
        val buffer = ByteBuffer.allocate(12).order(ByteOrder.BIG_ENDIAN)
        buffer.putShort(0x1234.toShort())
        buffer.putShort(flags.toShort())
        buffer.putShort(1)
        buffer.putShort(0)
        buffer.putShort(0)
        buffer.putShort(0)
        return buffer.array()
    }

    private fun nameAndType(): ByteArray {
        val out = ByteArrayOutputStream()
        "example.com".split('.').forEach { label ->
            out.write(label.length)
            out.write(label.toByteArray())
        }
        out.write(0)
        out.write(byteArrayOf(0, 1, 0, 1))
        return out.toByteArray()
    }

    private fun question(query: ByteArray): ByteArray {
        val parsed = DnsPacket.parseQuery(query)!!
        return query.copyOfRange(12, parsed.questionEnd)
    }

    private fun withEdnsSize(query: ByteArray, size: Int): ByteArray {
        val result = query.copyOf(query.size + 11)
        putU16(result, 10, 1)
        var offset = query.size
        result[offset++] = 0
        putU16(result, offset, 41)
        offset += 2
        putU16(result, offset, size)
        offset += 2
        repeat(6) { result[offset++] = 0 }
        return result
    }

    private fun fragmentHeader(nextHeader: Int, offsetField: Int): ByteArray {
        val header = ByteArray(8)
        header[0] = nextHeader.toByte()
        putU16(header, 2, offsetField)
        return header
    }

    private fun ipv6PacketWithExtensionHeaders(query: ByteArray): ByteArray {
        val hopByHop = byteArrayOf(60, 0, 0, 0, 0, 0, 0, 0)
        val destinationOptions = byteArrayOf(17, 0, 0, 0, 0, 0, 0, 0)
        return ipv6Packet(query, nextHeader = 0, extension = hopByHop + destinationOptions)
    }

    private fun ipv6Packet(query: ByteArray, nextHeader: Int, extension: ByteArray): ByteArray {
        val udpLength = 8 + query.size
        val payloadLength = extension.size + udpLength
        val packet = ByteBuffer.allocate(40 + payloadLength).order(ByteOrder.BIG_ENDIAN)
        packet.putInt(0x60000000)
        packet.putShort(payloadLength.toShort())
        packet.put(nextHeader.toByte())
        packet.put(64)
        packet.put(InetAddress.getByName("fd00:7654:6e73::2").address)
        packet.put(InetAddress.getByName("fd00:7654:6e73::1").address)
        packet.put(extension)
        packet.putShort(5555)
        packet.putShort(53)
        packet.putShort(udpLength.toShort())
        packet.putShort(0)
        packet.put(query)
        return packet.array()
    }

    private fun ipv4Packet(query: ByteArray): ByteArray {
        val totalLength = 20 + 8 + query.size
        val packet = ByteBuffer.allocate(totalLength).order(ByteOrder.BIG_ENDIAN)
        packet.put(0x45)
        packet.put(0)
        packet.putShort(totalLength.toShort())
        packet.putShort(0)
        packet.putShort(0)
        packet.put(64)
        packet.put(17)
        packet.putShort(0)
        packet.put(InetAddress.getByName("10.0.0.2").address)
        packet.put(InetAddress.getByName("10.0.0.1").address)
        packet.putShort(5555)
        packet.putShort(53)
        packet.putShort((8 + query.size).toShort())
        packet.putShort(0)
        packet.put(query)
        return packet.array()
    }

    private fun u16(data: ByteArray, offset: Int): Int =
        ((data[offset].toInt() and 0xff) shl 8) or (data[offset + 1].toInt() and 0xff)

    private fun putU16(data: ByteArray, offset: Int, value: Int) {
        data[offset] = (value ushr 8).toByte()
        data[offset + 1] = value.toByte()
    }
}