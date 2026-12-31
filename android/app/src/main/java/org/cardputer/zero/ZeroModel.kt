package org.cardputer.zero

import android.app.Application
import android.os.SystemClock
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope
import kotlinx.coroutines.*

internal enum class Step { ADDRESS, PROBE, PAIR, VERIFY, SAVE, CANCEL }
internal class SetupState(
    val address: String = "", val step: Step = Step.ADDRESS, val error: PairError? = null,
    val code: String = "", val confirm: Confirm = Confirm.COMPARE, val remaining: Int = 0,
)
internal class Device(val client: ZeroClient, val link: ScreenLink)

internal class ZeroModel(app: Application) : AndroidViewModel(app) {
    private val store = SessionStore(app)
    var setup by mutableStateOf(SetupState(step = Step.SAVE))
        private set
    var device by mutableStateOf<Device?>(null)
        private set
    private var pairing: Job? = null

    init {
        viewModelScope.launch {
            try {
                val session = withContext(Dispatchers.IO) { store.load() }
                if (session != null) activate(ZeroClient(session.address, session)) else setup = SetupState()
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                setup = SetupState(error = PairError.STORAGE)
            }
        }
    }

    private fun activate(client: ZeroClient) {
        setup = SetupState()
        device = Device(client, ScreenLink(viewModelScope, client))
    }

    fun edit(input: String) {
        if (setup.step == Step.ADDRESS && input.length <= 64) setup = SetupState(input)
    }

    fun connect() {
        val address = ZeroAddress.parse(setup.address) ?: return
        if (device != null || setup.step != Step.ADDRESS || pairing?.isActive == true) return
        pairing = viewModelScope.launch {
            val api = Pairing(ZeroClient(address))
            var pending: Pending? = null
            var error: PairError? = null
            try {
                setup = SetupState(address.text, Step.PROBE)
                api.probe()
                val start = api.start()
                pending = start
                val expires = SystemClock.elapsedRealtime() + start.seconds * 1000L
                val session = withTimeout(start.seconds * 1000L) {
                    var approved: Session? = null
                    while (approved == null) {
                        val left = expires - SystemClock.elapsedRealtime()
                        if (left <= 0) throw PairFailure(PairError.EXPIRED)
                        setup = SetupState(address.text, Step.PAIR, code = start.code, confirm = start.confirm,
                            remaining = ((left + 999) / 1000).toInt())
                        delay(minOf(left / 2, 1000L).coerceAtLeast(100))
                        approved = api.poll(start)
                    }
                    approved
                }
                pending = null
                setup = SetupState(address.text, Step.VERIFY)
                val client = ZeroClient(address, session)
                Pairing(client).verify()
                setup = SetupState(address.text, Step.SAVE)
                withContext(Dispatchers.IO) { store.save(session) }
                activate(client)
            } catch (_: TimeoutCancellationException) {
                error = PairError.EXPIRED
            } catch (e: CancellationException) {
                throw e
            } catch (e: PairFailure) {
                error = e.reason
            } catch (_: Exception) {
                error = PairError.STORAGE
            } finally {
                pending?.let {
                    setup = SetupState(address.text, Step.CANCEL)
                    withContext(NonCancellable) {
                        withTimeoutOrNull(2500) { try { api.cancel(it) } catch (_: PairFailure) { } }
                    }
                }
                if (device == null) setup = SetupState(address.text, error = error)
            }
        }
    }

    fun cancel() {
        if (setup.step == Step.PAIR || setup.step == Step.PROBE) pairing?.cancel()
    }

    fun forget() {
        device?.link?.release()
        device = null
        setup = SetupState(step = Step.SAVE)
        viewModelScope.launch {
            try {
                withContext(Dispatchers.IO) { store.clear() }
                setup = SetupState()
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                setup = SetupState(error = PairError.STORAGE)
            }
        }
    }
}
