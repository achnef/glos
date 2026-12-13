package app.glos

import android.app.Activity
import android.util.Log
import androidx.credentials.CredentialManager
import androidx.credentials.CustomCredential
import androidx.credentials.GetCredentialRequest
import androidx.credentials.exceptions.GetCredentialCancellationException
import com.google.android.libraries.identity.googleid.GetGoogleIdOption
import com.google.android.libraries.identity.googleid.GoogleIdTokenCredential
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/** Native "Sign in with Google": the account sheet slides up over the app, no browser. */
object GoogleSignIn {
    sealed class Result {
        data class Token(val idToken: String) : Result()
        object Cancelled : Result()
        /** Not set up (no client id, unregistered signature, no Google Play services): use the browser. */
        object Unavailable : Result()
    }

    suspend fun signIn(activity: Activity): Result {
        val account = Account(activity)
        val clientId = withContext(Dispatchers.IO) { try { account.googleClientId() } catch (_: Exception) { null } }
            ?: return Result.Unavailable
        val option = GetGoogleIdOption.Builder()
            .setServerClientId(clientId)
            .setFilterByAuthorizedAccounts(false)
            .setAutoSelectEnabled(false)
            .build()
        val request = GetCredentialRequest.Builder().addCredentialOption(option).build()
        return try {
            val cred = CredentialManager.create(activity).getCredential(activity, request).credential
            if (cred is CustomCredential && cred.type == GoogleIdTokenCredential.TYPE_GOOGLE_ID_TOKEN_CREDENTIAL) {
                Result.Token(GoogleIdTokenCredential.createFrom(cred.data).idToken)
            } else Result.Unavailable
        } catch (_: GetCredentialCancellationException) {
            Result.Cancelled
        } catch (e: Exception) {
            Log.w("Glos", "native Google sign-in unavailable: ${e.javaClass.simpleName} ${e.message}")
            Result.Unavailable
        }
    }
}
