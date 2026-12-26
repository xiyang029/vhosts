package com.xiyang.vhosts

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.net.VpnService
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import org.json.JSONObject
import java.util.concurrent.Executors

class MainActivity : FlutterFragmentActivity() {
    private val dnsChannelName = "vhosts/dns"
    private val dnsEventChannelName = "vhosts/dns/events"
    private var pendingVpnPermissionResult: MethodChannel.Result? = null
    private var dnsEventSink: EventChannel.EventSink? = null
    private val dnsExecutor = Executors.newCachedThreadPool()
    private val mainHandler = Handler(Looper.getMainLooper())

    private val vpnStatusReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) {
            dnsEventSink?.success(intent?.getStringExtra(DnsVpnService.EXTRA_STATUS))
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        registerReceiver(
            vpnStatusReceiver,
            IntentFilter(DnsVpnService.ACTION_STATUS),
            RECEIVER_NOT_EXPORTED,
        )
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, dnsChannelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "requestVpnPermission" -> requestVpnPermission(result)
                    "startVpn" -> {
                        val profile = call.argument<String>("profileJson").orEmpty()
                        val rules = call.argument<String>("hostRulesJson").orEmpty()
                        val serviceIntent = Intent(this, DnsVpnService::class.java)
                            .setAction(DnsVpnService.ACTION_START)
                            .putExtra(DnsVpnService.EXTRA_PROFILE, profile)
                            .putExtra(DnsVpnService.EXTRA_RULES, rules)
                        startForegroundService(serviceIntent)
                        result.success(true)
                    }
                    "stopVpn" -> {
                        startService(Intent(this, DnsVpnService::class.java).setAction(DnsVpnService.ACTION_STOP))
                        result.success(true)
                    }
                    "testDns" -> testDns(call.argument<String>("profileJson").orEmpty(), result)
                    else -> result.notImplemented()
                }
            }

        EventChannel(flutterEngine.dartExecutor.binaryMessenger, dnsEventChannelName)
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    dnsEventSink = events
                }

                override fun onCancel(arguments: Any?) {
                    dnsEventSink = null
                }
            })
    }

    private fun requestVpnPermission(result: MethodChannel.Result) {
        if (pendingVpnPermissionResult != null) {
            result.error("busy", "VPN permission request already in progress", null)
            return
        }
        val prepareIntent = VpnService.prepare(this)
        if (prepareIntent == null) {
            result.success(true)
            return
        }
        pendingVpnPermissionResult = result
        startActivityForResult(prepareIntent, VPN_PERMISSION_REQUEST_CODE)
    }

    private fun testDns(profileJson: String, result: MethodChannel.Result) {
        dnsExecutor.execute {
            try {
                val profile = DnsProfileConfig.fromJson(JSONObject(profileJson))
                val testResult = DnsTransport(
                    profile = profile,
                    networkProvider = { underlyingNetwork() },
                ).test()
                mainHandler.post { result.success(testResult.toMap()) }
            } catch (error: Exception) {
                mainHandler.post {
                    result.success(
                        mapOf(
                            "success" to false,
                            "latencyMs" to null,
                            "detail" to (error.message ?: "DNS 配置无效"),
                        ),
                    )
                }
            }
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == VPN_PERMISSION_REQUEST_CODE) {
            pendingVpnPermissionResult?.success(resultCode == RESULT_OK)
            pendingVpnPermissionResult = null
        }
    }

    override fun onDestroy() {
        try {
            unregisterReceiver(vpnStatusReceiver)
        } catch (_: Exception) {
        }
        dnsExecutor.shutdownNow()
        super.onDestroy()
    }

    companion object {
        private const val VPN_PERMISSION_REQUEST_CODE = 7101
    }
}