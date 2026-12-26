package com.xiyang.vhosts

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Intent
import android.net.VpnService
import android.os.Build
import android.os.ParcelFileDescriptor
import android.util.Log
import java.io.FileInputStream
import java.io.FileOutputStream
import java.io.IOException
import java.net.InetAddress
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.concurrent.ArrayBlockingQueue
import java.util.concurrent.ThreadPoolExecutor
import java.util.concurrent.TimeUnit
import org.json.JSONArray
import org.json.JSONObject

class DnsVpnService : VpnService() {
    private val lock = Any()
    private var generation = 0L
    private var activeFd: ParcelFileDescriptor? = null
    private var activeWorker: Thread? = null
    private var activeExecutor: ThreadPoolExecutor? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_STOP -> stopVpn()
            ACTION_START -> {
                stopTunnelOnly()
                startForeground(NOTIFICATION_ID, createNotification())
                broadcast(STATUS_STARTING)
                startTunnel(intent)
            }
            else -> {
                stopSelf()
                return START_NOT_STICKY
            }
        }
        return START_NOT_STICKY
    }

    private fun startTunnel(intent: Intent) {
        val profile = try {
            DnsProfileConfig.fromJson(JSONObject(intent.getStringExtra(EXTRA_PROFILE).orEmpty()))
        } catch (error: Exception) {
            Log.e(TAG, "Invalid DNS profile", error)
            broadcast(STATUS_ERROR)
            stopSelf()
            return
        }
        val rules = try {
            val array = JSONArray(intent.getStringExtra(EXTRA_RULES).orEmpty())
            buildList {
                for (index in 0 until array.length()) {
                    add(HostRuleConfig.fromJson(array.getJSONObject(index)))
                }
            }
        } catch (error: Exception) {
            Log.e(TAG, "Invalid hosts rules", error)
            emptyList()
        }

        val myGeneration = synchronized(lock) {
            generation += 1
            generation
        }
        val thread = Thread({
            var fd: ParcelFileDescriptor? = null
            val executor = createResolverExecutor()
            try {
                val transport = DnsTransport(
                    profile = profile,
                    hostRules = rules,
                    networkProvider = { underlyingNetwork() },
                    protect = { protect(it) },
                )
                val established = Builder()
                    .setSession("vhosts DNS")
                    .setMtu(TUN_MTU)
                    .addAddress(VPN_ADDRESS, 32)
                    .addAddress(VPN_IPV6_ADDRESS, 128)
                    .addDnsServer(DNS_ADDRESS)
                    .addDnsServer(DNS_IPV6_ADDRESS)
                    .addRoute(DNS_ADDRESS, 32)
                    .addRoute(DNS_IPV6_ADDRESS, 128)
                    .establish()
                    ?: throw IllegalStateException("无法建立 VPN 接口")
                fd = established
                synchronized(lock) {
                    if (generation != myGeneration) return@Thread
                    activeFd = established
                    activeExecutor = executor
                }
                broadcast(STATUS_STARTED)
                tunnelLoop(established, transport, executor, myGeneration)
            } catch (error: Exception) {
                if (isCurrent(myGeneration)) {
                    Log.e(TAG, "DNS VPN stopped unexpectedly", error)
                    broadcast(STATUS_ERROR)
                }
            } finally {
                executor.shutdownNow()
                closeQuietly(fd)
                val wasCurrent = synchronized(lock) {
                    if (generation == myGeneration) {
                        activeFd = null
                        activeExecutor = null
                        activeWorker = null
                        true
                    } else {
                        false
                    }
                }
                if (wasCurrent) broadcast(STATUS_STOPPED)
            }
        }, "vhosts-dns-worker")

        synchronized(lock) {
            if (generation == myGeneration) {
                activeWorker = thread
                thread.start()
            }
        }
    }

    private fun createResolverExecutor(): ThreadPoolExecutor {
        return ThreadPoolExecutor(
            RESOLVER_THREADS,
            RESOLVER_THREADS,
            0L,
            TimeUnit.MILLISECONDS,
            ArrayBlockingQueue(RESOLVER_QUEUE_CAPACITY),
            { runnable -> Thread(runnable, "vhosts-dns-resolve").apply { isDaemon = true } },
            ThreadPoolExecutor.DiscardPolicy(),
        )
    }

    private fun tunnelLoop(
        fd: ParcelFileDescriptor,
        transport: DnsTransport,
        executor: ThreadPoolExecutor,
        workerGeneration: Long,
    ) {
        FileInputStream(fd.fileDescriptor).use { input ->
            FileOutputStream(fd.fileDescriptor).use { output ->
                val packet = ByteArray(MAX_PACKET_SIZE)
                while (isCurrent(workerGeneration) && !Thread.currentThread().isInterrupted) {
                    val length = try {
                        input.read(packet)
                    } catch (error: IOException) {
                        if (isCurrent(workerGeneration)) Log.w(TAG, "TUN read failed", error)
                        break
                    }
                    if (length <= 0) continue
                    val request = IpPacketParser.parseDnsRequest(packet, length) ?: continue
                    val expectedDestination = if (request.isIpv6) DNS_IPV6_ADDRESS_BYTES else DNS_ADDRESS_BYTES
                    if (!request.destination.contentEquals(expectedDestination)) continue
                    // 线程池采用 DiscardPolicy，队列满时 execute() 会静默丢弃，不会阻塞 TUN 读取线程。
                    executor.execute {
                        handleRequest(request, transport, output, workerGeneration)
                    }
                }
            }
        }
    }

    private fun handleRequest(
        request: IpPacketParser.DnsRequest,
        transport: DnsTransport,
        output: FileOutputStream,
        workerGeneration: Long,
    ) {
        if (!isCurrent(workerGeneration)) return
        val response = try {
            transport.resolve(request.query)
        } catch (error: Exception) {
            Log.w(TAG, "DNS upstream request failed", error)
            DnsPacket.servfail(request.query)
        }
        if (response.isEmpty() || !isCurrent(workerGeneration)) return
        val payloadLimit = DnsPacket.udpResponseLimit(request.query, request.isIpv6)
        val payload = DnsPacket.truncateForUdp(response, request.query, payloadLimit)
        val packet = if (request.isIpv6) {
            buildIpv6UdpResponse(
                source = request.destination,
                destination = request.source,
                sourcePort = DNS_PORT,
                destinationPort = request.sourcePort,
                payload = payload,
            )
        } else {
            buildUdpResponse(
                source = request.destination,
                destination = request.source,
                sourcePort = DNS_PORT,
                destinationPort = request.sourcePort,
                payload = payload,
            )
        }
        try {
            synchronized(output) { output.write(packet) }
        } catch (error: IOException) {
            if (isCurrent(workerGeneration)) Log.w(TAG, "TUN write failed", error)
        }
    }

    private fun buildUdpResponse(
        source: ByteArray,
        destination: ByteArray,
        sourcePort: Int,
        destinationPort: Int,
        payload: ByteArray,
    ): ByteArray {
        val totalLength = 20 + 8 + payload.size
        val packet = ByteBuffer.allocate(totalLength).order(ByteOrder.BIG_ENDIAN)
        packet.put(0x45)
        packet.put(0)
        packet.putShort(totalLength.toShort())
        packet.putShort(0)
        packet.putShort(0)
        packet.put(64)
        packet.put(17)
        packet.putShort(0)
        packet.put(source)
        packet.put(destination)
        packet.putShort(sourcePort.toShort())
        packet.putShort(destinationPort.toShort())
        packet.putShort((8 + payload.size).toShort())
        packet.putShort(0)
        packet.put(payload)
        val result = packet.array()
        putU16(result, 10, checksum(result, 0, 20))
        putU16(result, 26, udpChecksum(result, 20, payload.size + 8))
        return result
    }

    private fun udpChecksum(packet: ByteArray, udpOffset: Int, udpLength: Int): Int {
        var sum = 0L
        for (index in 12 until 20 step 2) sum += u16At(packet, index).toLong()
        sum += 17
        sum += udpLength
        for (index in udpOffset until udpOffset + udpLength step 2) {
            sum += if (index + 1 < packet.size) {
                u16At(packet, index).toLong()
            } else {
                ((packet[index].toInt() and 0xff) shl 8).toLong()
            }
        }
        return foldChecksum(sum)
    }

    private fun buildIpv6UdpResponse(
        source: ByteArray,
        destination: ByteArray,
        sourcePort: Int,
        destinationPort: Int,
        payload: ByteArray,
    ): ByteArray {
        val udpLength = 8 + payload.size
        val packet = ByteBuffer.allocate(40 + udpLength).order(ByteOrder.BIG_ENDIAN)
        packet.putInt(0x60000000)
        packet.putShort(udpLength.toShort())
        packet.put(17)
        packet.put(64)
        packet.put(source)
        packet.put(destination)
        packet.putShort(sourcePort.toShort())
        packet.putShort(destinationPort.toShort())
        packet.putShort(udpLength.toShort())
        packet.putShort(0)
        packet.put(payload)
        val result = packet.array()
        putU16(result, 46, ipv6UdpChecksum(result, udpLength))
        return result
    }

    private fun ipv6UdpChecksum(packet: ByteArray, udpLength: Int): Int {
        var sum = 0L
        for (index in 8 until 40 step 2) sum += u16At(packet, index).toLong()
        sum += (udpLength ushr 16).toLong()
        sum += (udpLength and 0xffff).toLong()
        sum += 17
        for (index in 40 until 40 + udpLength step 2) {
            sum += if (index + 1 < packet.size) {
                u16At(packet, index).toLong()
            } else {
                ((packet[index].toInt() and 0xff) shl 8).toLong()
            }
        }
        return foldChecksum(sum)
    }

    private fun checksum(packet: ByteArray, offset: Int, length: Int): Int {
        var sum = 0L
        for (index in offset until offset + length step 2) sum += u16At(packet, index).toLong()
        return foldChecksum(sum)
    }

    private fun foldChecksum(value: Long): Int {
        var sum = value
        while (sum ushr 16 != 0L) sum = (sum and 0xffff) + (sum ushr 16)
        return sum.inv().toInt() and 0xffff
    }

    private fun u16At(data: ByteArray, offset: Int): Int =
        ((data[offset].toInt() and 0xff) shl 8) or (data[offset + 1].toInt() and 0xff)

    private fun putU16(data: ByteArray, offset: Int, value: Int) {
        data[offset] = (value ushr 8).toByte()
        data[offset + 1] = value.toByte()
    }

    private fun isCurrent(targetGeneration: Long): Boolean =
        synchronized(lock) { generation == targetGeneration }

    private fun stopVpn() {
        broadcast(STATUS_STOPPING)
        stopTunnelOnly()
        stopForeground(STOP_FOREGROUND_REMOVE)
        broadcast(STATUS_STOPPED)
        stopSelf()
    }

    private fun stopTunnelOnly() {
        val fd: ParcelFileDescriptor?
        val executor: ThreadPoolExecutor?
        val worker: Thread?
        synchronized(lock) {
            generation += 1
            fd = activeFd
            activeFd = null
            executor = activeExecutor
            activeExecutor = null
            worker = activeWorker
            activeWorker = null
        }
        closeQuietly(fd)
        executor?.shutdownNow()
        worker?.interrupt()
    }

    private fun closeQuietly(fd: ParcelFileDescriptor?) {
        try {
            fd?.close()
        } catch (_: Exception) {
        }
    }

    private fun createNotification(): Notification {
        val channelId = "vhosts_dns"
        val manager = getSystemService(NotificationManager::class.java)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            manager.createNotificationChannel(
                NotificationChannel(channelId, "vhosts DNS", NotificationManager.IMPORTANCE_LOW),
            )
        }
        val pendingIntent = PendingIntent.getActivity(
            this,
            0,
            Intent(this, MainActivity::class.java),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        return Notification.Builder(this, channelId)
            .setSmallIcon(android.R.drawable.stat_sys_warning)
            .setContentTitle("vhosts DNS")
            .setContentText("自定义 DNS 正在运行")
            .setContentIntent(pendingIntent)
            .setOngoing(true)
            .build()
    }

    private fun broadcast(status: String) {
        sendBroadcast(Intent(ACTION_STATUS).setPackage(packageName).putExtra(EXTRA_STATUS, status))
    }

    override fun onDestroy() {
        stopTunnelOnly()
        super.onDestroy()
    }

    companion object {
        const val ACTION_START = "com.xiyang.vhosts.action.START_DNS_VPN"
        const val ACTION_STOP = "com.xiyang.vhosts.action.STOP_DNS_VPN"
        const val ACTION_STATUS = "com.xiyang.vhosts.action.DNS_VPN_STATUS"
        const val EXTRA_PROFILE = "profileJson"
        const val EXTRA_RULES = "hostRulesJson"
        const val EXTRA_STATUS = "status"
        const val STATUS_STARTING = "starting"
        const val STATUS_STARTED = "started"
        const val STATUS_STOPPING = "stopping"
        const val STATUS_STOPPED = "stopped"
        const val STATUS_ERROR = "error"
        private const val TAG = "DnsVpnService"
        private const val NOTIFICATION_ID = 1001
        private const val TUN_MTU = 1500
        private const val DNS_PORT = 53
        private const val MAX_PACKET_SIZE = 32767
        private const val RESOLVER_THREADS = 4
        private const val RESOLVER_QUEUE_CAPACITY = 128
        private const val VPN_ADDRESS = "10.0.0.2"
        private const val DNS_ADDRESS = "10.0.0.1"
        private const val VPN_IPV6_ADDRESS = "fd00:7654:6e73::2"
        private const val DNS_IPV6_ADDRESS = "fd00:7654:6e73::1"
        private val DNS_ADDRESS_BYTES: ByteArray by lazy { InetAddress.getByName(DNS_ADDRESS).address }
        private val DNS_IPV6_ADDRESS_BYTES: ByteArray by lazy { InetAddress.getByName(DNS_IPV6_ADDRESS).address }
    }
}

internal object IpPacketParser {
    private const val UDP_HEADER = 17
    private const val IPV4_MIN_HEADER = 20
    private const val IPV6_HEADER = 40
    private const val UDP_HEADER_LENGTH = 8
    private const val FRAGMENT_HEADER = 44
    private const val AH_HEADER = 51
    private const val MAX_EXTENSION_HEADERS = 8
    private val IPV6_EXTENSION_HEADERS = setOf(0, 43, FRAGMENT_HEADER, AH_HEADER, 60)

    data class DnsRequest(
        val isIpv6: Boolean,
        val source: ByteArray,
        val destination: ByteArray,
        val sourcePort: Int,
        val destinationPort: Int,
        val query: ByteArray,
    )

    fun parseDnsRequest(packet: ByteArray, length: Int): DnsRequest? {
        if (length < 1 || length > packet.size) return null
        return when (packet[0].toInt() ushr 4) {
            4 -> parseIpv4(packet, length)
            6 -> parseIpv6(packet, length)
            else -> null
        }
    }

    private fun parseIpv4(packet: ByteArray, length: Int): DnsRequest? {
        if (length < IPV4_MIN_HEADER + UDP_HEADER_LENGTH) return null
        if ((packet[0].toInt() ushr 4) != 4) return null
        val ihl = (packet[0].toInt() and 0x0f) * 4
        if (ihl < IPV4_MIN_HEADER || length < ihl + UDP_HEADER_LENGTH) return null
        if (packet[9].toInt() and 0xff != UDP_HEADER) return null
        val totalLength = u16(packet, 2)
        if (totalLength < ihl + UDP_HEADER_LENGTH || totalLength > length) return null
        // 非首片 IPv4 分片不包含 UDP 头。
        if ((u16(packet, 6) and 0x1fff) != 0) return null
        val udpOffset = ihl
        val destinationPort = u16(packet, udpOffset + 2)
        if (destinationPort != 53) return null
        val udpLength = u16(packet, udpOffset + 4)
        if (udpLength < UDP_HEADER_LENGTH || udpOffset + udpLength > totalLength) return null
        return DnsRequest(
            isIpv6 = false,
            source = packet.copyOfRange(12, 16),
            destination = packet.copyOfRange(16, 20),
            sourcePort = u16(packet, udpOffset),
            destinationPort = destinationPort,
            query = packet.copyOfRange(udpOffset + UDP_HEADER_LENGTH, udpOffset + udpLength),
        )
    }

    private fun parseIpv6(packet: ByteArray, length: Int): DnsRequest? {
        if (length < IPV6_HEADER + UDP_HEADER_LENGTH) return null
        if ((packet[0].toInt() ushr 4) != 6) return null
        val payloadLength = u16(packet, 4)
        if (payloadLength == 0) return null
        val packetLength = IPV6_HEADER + payloadLength
        if (packetLength > length) return null
        val udpOffset = ipv6UdpOffset(packet, packetLength) ?: return null
        val destinationPort = u16(packet, udpOffset + 2)
        if (destinationPort != 53) return null
        val udpLength = u16(packet, udpOffset + 4)
        if (udpLength < UDP_HEADER_LENGTH || udpOffset + udpLength > packetLength) return null
        return DnsRequest(
            isIpv6 = true,
            source = packet.copyOfRange(8, 24),
            destination = packet.copyOfRange(24, 40),
            sourcePort = u16(packet, udpOffset),
            destinationPort = destinationPort,
            query = packet.copyOfRange(udpOffset + UDP_HEADER_LENGTH, udpOffset + udpLength),
        )
    }

    /** 跳过 IPv6 扩展头链返回 UDP 头偏移；链过长、非首片或畸形包返回 null。 */
    private fun ipv6UdpOffset(packet: ByteArray, length: Int): Int? {
        if (length < IPV6_HEADER || length > packet.size) return null
        var nextHeader = packet[6].toInt() and 0xff
        var offset = IPV6_HEADER
        repeat(MAX_EXTENSION_HEADERS) {
            if (nextHeader == UDP_HEADER) {
                return if (offset + UDP_HEADER_LENGTH <= length) offset else null
            }
            if (nextHeader !in IPV6_EXTENSION_HEADERS || offset + 8 > length) return null
            val headerStart = offset
            val headerLength = when (nextHeader) {
                FRAGMENT_HEADER -> {
                    val fragmentField = u16(packet, headerStart + 2)
                    // 非首片（分片偏移非 0）不包含 UDP 头。
                    if ((fragmentField and 0xfff8) != 0) return null
                    8
                }
                AH_HEADER -> ((packet[headerStart + 1].toInt() and 0xff) * 4) + 8
                else -> ((packet[headerStart + 1].toInt() and 0xff) * 8) + 8
            }
            if (headerStart + headerLength > length) return null
            // 下一个头类型位于扩展头的第一个字节。
            nextHeader = packet[headerStart].toInt() and 0xff
            offset = headerStart + headerLength
        }
        return null
    }

    private fun u16(data: ByteArray, offset: Int): Int =
        ((data[offset].toInt() and 0xff) shl 8) or (data[offset + 1].toInt() and 0xff)
}