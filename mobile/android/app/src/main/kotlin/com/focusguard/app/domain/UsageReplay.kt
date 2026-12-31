package com.focusguard.app.domain

/** Replay ordered evidence. Never project a resume backwards through a lock. */
object UsageReplay {
    fun apply(history:List<Transition>, timeline:Timeline, groupRotations:Boolean=false) {
        // Vivo can publish RESUMED just before KEYGUARD_HIDDEN. Delay that
        // resume until unlock, without billing any of the locked interval.

        var pending: Transition? = null
        var asleep = false
        var locked = false
        // A STOP can belong to the destroyed instance. Only a later matching
        // PAUSE without intervening transitions proves the replacement survived.
        fun recreation(at:Int):Boolean {
            val pause=history.getOrNull(at) ?: return false
            val resume=history.getOrNull(at+1) ?: return false
            return pause.kind==Kind.PAUSE && resume.kind==Kind.RESUME &&
                pause.pkg==resume.pkg && pause.component==resume.component &&
                resume.time-pause.time in 0..Tracking.VERIFY
        }
        fun lateStop(at:Int):Boolean {
            if(!recreation(at-2)) return false
            val stop=history.getOrNull(at) ?: return false
            val next=history.getOrNull(at+1) ?: return false
            val resume=history[at-1]
            return stop.kind==Kind.STOP && next.kind==Kind.PAUSE &&
                stop.pkg==resume.pkg && next.pkg==resume.pkg &&
                stop.component==resume.component && next.component==resume.component &&
                resume.component.isNotBlank() && stop.time-resume.time in 0..Tracking.VERIFY &&
                listOf(stop,next,resume,history[at-2]).all { it.instance==null }
        }
        for ((i,event) in history.withIndex()) {
            if(event.kind==Kind.STOP && lateStop(i)) continue
            // Collapse an in-package activity recreation only when no other
            // foreground, keyguard or screen transition intervened.
            if(groupRotations && event.pkg==timeline.open?.pkg) {
                val pauseIndex=if(event.kind==Kind.PAUSE) i else i-1
                if((event.kind==Kind.PAUSE || event.kind==Kind.RESUME) &&
                    recreation(pauseIndex) && history.getOrNull(pauseIndex+2)?.kind!=Kind.STOP) continue
            }
            if (event.synthetic && timeline.open?.pkg == event.pkg) continue
            when(event.kind) {
                Kind.OFF,Kind.LOCK,Kind.BOOT,Kind.SHUTDOWN -> {
                    asleep=true
                    if(event.kind!=Kind.OFF) locked=true
                    pending=null
                }
                Kind.RESUME -> if(asleep && !event.synthetic) pending=event
                Kind.PAUSE,Kind.STOP -> if(event.pkg==pending?.pkg) pending=null
                Kind.UNLOCK,Kind.INTERACTIVE -> {
                    if(event.kind==Kind.UNLOCK) locked=false
                    if(!locked) asleep=false
                }
                else -> Unit
            }
            timeline.accept(event)
            if(!asleep && pending!=null) {
                if(event.time-pending.time in 0..3000L) timeline.accept(pending.copy(time=event.time))
                pending=null
            }
        }
    }
}
