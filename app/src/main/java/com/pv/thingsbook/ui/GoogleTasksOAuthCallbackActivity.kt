package com.pv.thingsbook.ui

import android.app.Activity
import android.content.Intent
import android.os.Bundle
import com.pv.thingsbook.MainActivity
import com.pv.thingsbook.data.remote.GoogleTasksService

class GoogleTasksOAuthCallbackActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val rawUri = intent?.dataString.orEmpty()
        if (rawUri.isNotBlank()) {
            GoogleTasksService.handleIncomingOAuthRedirectUri(rawUri)
        }
        val bringMainToFront = Intent(this, MainActivity::class.java).apply {
            addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP)
        }
        startActivity(bringMainToFront)
        finish()
    }
}
