package com.nano71.glutassistantn

import android.content.Context
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities

/**
 * 校园网 WiFi 网络绑定工具。
 *
 * 背景：连接校园 WiFi 但未认证时，Android 系统会把应用流量切到移动网络
 * （"该 WiFi 无法访问互联网"），导致校园网门户口令登录请求从 4G/5G 发出、
 * 网关无法为本机建立会话——设备不会出现在在线设备列表中。
 * 通过 ConnectivityManager.bindProcessToNetwork 把进程绑定到 WiFi 的 Network，
 * 之后进程内所有 socket（含 Dart 的 HttpClient）都走 WiFi，登录请求即来自
 * 本机校园网链路，网关即可为该设备建立会话。
 */
object CampusNetWifiBinder {
    private var boundNetwork: Network? = null

    private fun connectivityManager(context: Context): ConnectivityManager? =
        context.getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager

    /** 当前是否存在一个可用的 WiFi 网络（已连接）。 */
    private fun findWifiNetwork(cm: ConnectivityManager): Network? {
        val networks = cm.allNetworks
        for (network in networks) {
            val caps = cm.getNetworkCapabilities(network) ?: continue
            if (caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI)) {
                return network
            }
        }
        return null
    }

    /** 把进程绑定到 WiFi 网络；成功返回 null，失败返回错误消息。 */
    fun bindToWifi(context: Context): String? {
        val cm = connectivityManager(context) ?: return "No connectivity manager"
        val wifi = findWifiNetwork(cm) ?: return "No WiFi network"
        val ok = cm.bindProcessToNetwork(wifi)
        if (!ok) return "bindProcessToNetwork failed"
        boundNetwork = wifi
        return null
    }

    /** 解除进程的网络绑定，恢复系统默认路由（移动网络/WiFi 自动）。 */
    fun unbindWifi(context: Context): String? {
        val cm = connectivityManager(context) ?: return "No connectivity manager"
        cm.bindProcessToNetwork(null)
        boundNetwork = null
        return null
    }

    /** 当前绑定状态信息，便于调试/展示。 */
    fun getStatus(context: Context): Map<String, Any?> {
        val cm = connectivityManager(context) ?: return mapOf("bound" to false)
        val bound = boundNetwork
        val caps = if (bound != null) cm.getNetworkCapabilities(bound) else null
        return mapOf(
            "bound" to (bound != null),
            "hasWifi" to (findWifiNetwork(cm) != null),
            "wifi" to (caps?.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) ?: false),
        )
    }
}
