package com.focusguard.app.wellbeing

/** Storage queue only. Sequence numbers protect arrivals during an in-flight read. */
internal class HintBuffer {
    data class Snapshot(val events:List<Observation>, val through:Long, val overflow:Boolean)
    private val queue=mutableListOf<Pair<Long,Observation>>()
    private var sequence=0L
    private var droppedAt=0L
    fun offer(h:Observation) {
        val id=++sequence
        if(queue.size>=512) {
            droppedAt=id
            val ordinary=queue.indexOfFirst { !it.second.off && it.second.shield==null }
            if(ordinary<0 && !h.off && h.shield==null) return
            queue.removeAt(maxOf(0,ordinary))
        }
        queue.add(id to h)
    }
    fun snapshot()=Snapshot(queue.map { it.second },sequence,droppedAt!=0L)
    fun ack(snapshot:Snapshot) {
        queue.removeAll { it.first<=snapshot.through }
        if(droppedAt<=snapshot.through) droppedAt=0L
    }
    fun clear() { queue.clear(); droppedAt=0L }
}
