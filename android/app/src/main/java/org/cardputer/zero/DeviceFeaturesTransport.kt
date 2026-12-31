package org.cardputer.zero

import org.json.JSONArray
import org.json.JSONObject

internal data class LaunchApp(val id: String, val name: String, val terminal: Boolean, val icon: String)
internal fun parseApp(row: JSONObject) = LaunchApp(row.required("id"), row.required("name"),
    row.get("terminal") as Boolean, row.field("icon"))

internal suspend fun FeatureTransport.featureApps(): List<LaunchApp> {
    val apps = featureJson("/api/apps") as JSONArray
    return List(apps.length()) { parseApp(apps.getJSONObject(it)) }.distinctBy { it.id }
}

internal fun canLaunchDirectly(foreground: JSONObject) = foreground.opt("launcher") == true

// Return false only when replacing a running app needs explicit consent.
internal suspend fun FeatureTransport.launchFeatureApp(app: LaunchApp, confirmed: Boolean = false): Boolean {
    require(!app.terminal)
    if (!confirmed && !canLaunchDirectly(featureJson("/api/apps/foreground") as JSONObject)) return false
    val result = featureJson("/api/apps/open", JSONObject().put("id", app.id).jsonBody(), 25) as JSONObject
    require(!result.has("error") && (!result.has("ok") || result.getBoolean("ok")))
    return true
}

internal data class DeviceBattery(val percent: Int, val charging: Boolean, val remaining: Long?)
internal fun parseBattery(data: JSONObject?): DeviceBattery? {
    val percent = data?.optInt("capacity", -1)?.takeIf { it in 0..100 } ?: return null
    val status = data.field("status")
    return DeviceBattery(percent, status == "Charging" || status == "Full",
        data.optLong("time_to_empty_now").takeIf { status == "Discharging" && it > 0 })
}

internal data class DeviceStatus(val hostname: String, val battery: DeviceBattery?, val tempC: Double,
                                val uptime: Long, val freeMemory: Long, val totalMemory: Long,
                                val freeDisk: Long, val totalDisk: Long)

internal suspend fun FeatureTransport.deviceStatus(): DeviceStatus {
    val row = featureJson("/api/sys") as JSONObject
    return DeviceStatus(row.field("hostname"), parseBattery(row.optJSONObject("battery")), row.getDouble("tempC"),
        row.getLong("uptimeSec"), row.getLong("memAvailMB"), row.getLong("memTotalMB"),
        row.getLong("diskFree"), row.getLong("diskTotal"))
}
