package com.carriez.flutter_hbb

import android.content.Context
import android.os.SystemClock
import android.text.Editable
import android.text.InputType
import android.text.TextWatcher
import android.util.AttributeSet
import android.view.KeyEvent
import android.view.inputmethod.BaseInputConnection
import android.view.inputmethod.EditorInfo
import android.view.inputmethod.InputConnection
import android.view.inputmethod.InputConnectionWrapper
import android.widget.EditText

/**
 * Invisible native EditText that intercepts Android InputConnection directly so
 * third-party CJK keyboards and Voice-to-Text engines (commitText / setComposingText
 * + finishComposingText / deleteSurroundingText / sendKeyEvent) deliver complete
 * sentences reliably to the remote desktop without Flutter's TextField sentinel hack.
 */
class RemoteImeEditText @JvmOverloads constructor(
    context: Context,
    attrs: AttributeSet? = null
) : EditText(context, attrs) {

    var onCommitText: ((String) -> Unit)? = null
    var onSpecialKey: ((Int) -> Unit)? = null

    private var activeInputConnection: RemoteImeInputConnection? = null
    private var inInputConnectionCall = false
    private var suppressWatcher = false
    private var lastSyncedText: String = ""
    private var lastDeleteAtMs: Long = 0L
    private var lastEnterAtMs: Long = 0L

    init {
        isFocusable = true
        isFocusableInTouchMode = true
        isCursorVisible = false
        background = null
        alpha = 0f
        setPadding(0, 0, 0, 0)
        // Enable normal multiline text with full IME features (pinyin + voice-to-text)
        inputType = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_FLAG_MULTI_LINE
        // Prevent landscape fullscreen extract editor from covering the remote screen
        imeOptions = EditorInfo.IME_FLAG_NO_EXTRACT_UI or
            EditorInfo.IME_FLAG_NO_FULLSCREEN or
            EditorInfo.IME_ACTION_NONE

        addTextChangedListener(object : TextWatcher {
            override fun beforeTextChanged(s: CharSequence?, start: Int, count: Int, after: Int) {}
            override fun onTextChanged(s: CharSequence?, start: Int, before: Int, count: Int) {}
            override fun afterTextChanged(s: Editable?) {
                if (suppressWatcher || s == null) return
                val current = s.toString()
                if (inInputConnectionCall) {
                    lastSyncedText = current
                    return
                }
                // Fallback for exotic voice engines or clipboard paste that mutate Editable directly
                val composingStart = BaseInputConnection.getComposingSpanStart(s)
                val composingEnd = BaseInputConnection.getComposingSpanEnd(s)
                if (composingStart >= 0 && composingEnd > composingStart) {
                    return
                }
                val prev = lastSyncedText
                lastSyncedText = current
                if (current.length > prev.length && current.startsWith(prev)) {
                    val added = current.substring(prev.length)
                    if (added.isNotEmpty()) {
                        dispatchCommittedText(added)
                    }
                } else if (current.isNotEmpty() && current != prev) {
                    // Find common prefix in case Editable was replaced
                    var common = 0
                    while (common < prev.length && common < current.length && prev[common] == current[common]) {
                        common++
                    }
                    val added = current.substring(common)
                    if (added.isNotEmpty()) {
                        dispatchCommittedText(added)
                    }
                }
                trimBufferIfNeeded(s)
            }
        })
    }

    fun resetBuffer() {
        suppressWatcher = true
        try {
            activeInputConnection?.clearComposingState()
            setText("")
            lastSyncedText = ""
        } finally {
            suppressWatcher = false
        }
    }

    private fun trimBufferIfNeeded(s: Editable?) {
        if (s == null || s.length <= 256) return
        val composingStart = BaseInputConnection.getComposingSpanStart(s)
        if (composingStart >= 0) return
        post {
            val editable = text ?: return@post
            if (editable.length > 256 && BaseInputConnection.getComposingSpanStart(editable) < 0) {
                suppressWatcher = true
                try {
                    editable.clear()
                    lastSyncedText = ""
                } finally {
                    suppressWatcher = false
                }
            }
        }
    }

    private fun dispatchCommittedText(raw: String) {
        if (raw.isEmpty()) return
        if (raw == "\n" || raw == "\r\n" || raw == "\r") {
            onSpecialKey?.invoke(KeyEvent.KEYCODE_ENTER)
        } else {
            onCommitText?.invoke(raw)
        }
    }

    private fun emitDeleteIfNotDuplicate(isRepeat: Boolean) {
        val now = SystemClock.uptimeMillis()
        if (isRepeat || now - lastDeleteAtMs > 30L) {
            lastDeleteAtMs = now
            onSpecialKey?.invoke(KeyEvent.KEYCODE_DEL)
        }
    }

    private fun emitEnterIfNotDuplicate(isRepeat: Boolean) {
        val now = SystemClock.uptimeMillis()
        if (isRepeat || now - lastEnterAtMs > 30L) {
            lastEnterAtMs = now
            onSpecialKey?.invoke(KeyEvent.KEYCODE_ENTER)
        }
    }

    override fun onKeyDown(keyCode: Int, event: KeyEvent?): Boolean {
        if (keyCode == KeyEvent.KEYCODE_DEL) {
            emitDeleteIfNotDuplicate((event?.repeatCount ?: 0) > 0)
            return super.onKeyDown(keyCode, event)
        }
        if (keyCode == KeyEvent.KEYCODE_ENTER || keyCode == KeyEvent.KEYCODE_NUMPAD_ENTER) {
            emitEnterIfNotDuplicate((event?.repeatCount ?: 0) > 0)
            return true
        }
        return super.onKeyDown(keyCode, event)
    }

    override fun onCreateInputConnection(outAttrs: EditorInfo): InputConnection? {
        val base = super.onCreateInputConnection(outAttrs) ?: return null
        outAttrs.imeOptions = outAttrs.imeOptions or
            EditorInfo.IME_FLAG_NO_EXTRACT_UI or
            EditorInfo.IME_FLAG_NO_FULLSCREEN
        val wrapper = RemoteImeInputConnection(base)
        activeInputConnection = wrapper
        return wrapper
    }

    private inner class RemoteImeInputConnection(
        target: InputConnection
    ) : InputConnectionWrapper(target, true) {

        private var composingText: String = ""

        fun clearComposingState() {
            composingText = ""
        }

        private inline fun <T> guarded(block: () -> T): T {
            inInputConnectionCall = true
            return try {
                block()
            } finally {
                inInputConnectionCall = false
            }
        }

        override fun commitText(text: CharSequence?, newCursorPosition: Int): Boolean {
            return guarded {
                val res = super.commitText(text, newCursorPosition)
                if (!text.isNullOrEmpty()) {
                    composingText = ""
                    dispatchCommittedText(text.toString())
                    trimBufferIfNeeded(this@RemoteImeEditText.text)
                }
                res
            }
        }

        override fun setComposingText(text: CharSequence?, newCursorPosition: Int): Boolean {
            return guarded {
                composingText = text?.toString() ?: ""
                super.setComposingText(text, newCursorPosition)
            }
        }

        override fun finishComposingText(): Boolean {
            return guarded {
                val pending = composingText
                composingText = ""
                if (pending.isNotEmpty()) {
                    dispatchCommittedText(pending)
                    trimBufferIfNeeded(this@RemoteImeEditText.text)
                }
                super.finishComposingText()
            }
        }

        override fun deleteSurroundingText(beforeLength: Int, afterLength: Int): Boolean {
            return guarded {
                if (beforeLength > 0) {
                    val now = SystemClock.uptimeMillis()
                    lastDeleteAtMs = now
                    val count = beforeLength.coerceAtMost(32)
                    repeat(count) {
                        onSpecialKey?.invoke(KeyEvent.KEYCODE_DEL)
                    }
                }
                super.deleteSurroundingText(beforeLength, afterLength)
            }
        }

        override fun deleteSurroundingTextInCodePoints(beforeLength: Int, afterLength: Int): Boolean {
            return guarded {
                if (beforeLength > 0) {
                    val now = SystemClock.uptimeMillis()
                    lastDeleteAtMs = now
                    val count = beforeLength.coerceAtMost(32)
                    repeat(count) {
                        onSpecialKey?.invoke(KeyEvent.KEYCODE_DEL)
                    }
                }
                super.deleteSurroundingTextInCodePoints(beforeLength, afterLength)
            }
        }

        override fun sendKeyEvent(event: KeyEvent?): Boolean {
            return guarded {
                if (event != null && event.action == KeyEvent.ACTION_DOWN) {
                    when (event.keyCode) {
                        KeyEvent.KEYCODE_DEL -> {
                            emitDeleteIfNotDuplicate(event.repeatCount > 0)
                        }
                        KeyEvent.KEYCODE_ENTER, KeyEvent.KEYCODE_NUMPAD_ENTER -> {
                            if (composingText.isNotEmpty()) {
                                val pending = composingText
                                composingText = ""
                                dispatchCommittedText(pending)
                            }
                            emitEnterIfNotDuplicate(event.repeatCount > 0)
                        }
                    }
                }
                super.sendKeyEvent(event)
            }
        }

        override fun performEditorAction(editorAction: Int): Boolean {
            return guarded {
                when (editorAction) {
                    EditorInfo.IME_ACTION_DONE,
                    EditorInfo.IME_ACTION_GO,
                    EditorInfo.IME_ACTION_SEARCH,
                    EditorInfo.IME_ACTION_SEND,
                    EditorInfo.IME_ACTION_NEXT -> {
                        if (composingText.isNotEmpty()) {
                            val pending = composingText
                            composingText = ""
                            dispatchCommittedText(pending)
                        }
                        onSpecialKey?.invoke(KeyEvent.KEYCODE_ENTER)
                        true
                    }
                    else -> super.performEditorAction(editorAction)
                }
            }
        }
    }
}
