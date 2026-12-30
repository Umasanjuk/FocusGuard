package com.focusguard.app.study

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.provider.ContactsContract
import android.provider.ContactsContract.CommonDataKinds.Phone
import android.telephony.PhoneNumberUtils
import com.focusguard.app.data.ContactVault
import java.util.UUID

/** Picker grants are temporary. No provider URI or number crosses the Flutter bridge. */
class EmergencyContact(private val ctx: Context) {
    private val refs = ctx.getSharedPreferences("emergency_contacts_refs",Context.MODE_PRIVATE)
    val available get() = refs.contains("ref") && refs.contains("target")
    fun save(uri: Uri) {
        require(uri.scheme == "content" && uri.authority == ContactsContract.AUTHORITY)
        val number = ctx.contentResolver.query(uri,arrayOf(Phone.NUMBER),null,null,null)?.use {
            check(it.moveToFirst())
            PhoneNumberUtils.normalizeNumber(it.getString(0))
        }
        require(number != null && number.matches(Regex("[+]?[0-9]{3,20}")))
        check(refs.edit().putString("ref",UUID.randomUUID().toString())
            .putString("label","Parents").putString("target",ContactVault.dial(number,true)).commit())
    }
    fun dialIntent(): Intent {
        val sealed = requireNotNull(refs.getString("target",null))
        return Intent(Intent.ACTION_DIAL,Uri.fromParts("tel",ContactVault.dial(sealed,false),null))
    }
    fun clear() { refs.edit().clear().commit() }
}
