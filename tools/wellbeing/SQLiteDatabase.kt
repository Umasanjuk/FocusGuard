// Host-only subset for exercising the real Android store against SQLite via JDBC.
// Outside every Android source set. Cursor positions in the store are zero-based.
package android.database.sqlite

import java.sql.*

class SQLiteDatabase(val connection:Connection) {
    fun inTransaction()=!connection.autoCommit
    class Statement(private val s:PreparedStatement):AutoCloseable {
        fun bindString(i:Int,v:String)=s.setString(i,v)
        fun bindLong(i:Int,v:Long)=s.setLong(i,v)
        fun executeInsert():Long {
            if(s.executeUpdate()==0) return -1
            return s.generatedKeys.use { check(it.next()); it.getLong(1) }
        }
        override fun close()=s.close()
    }
    fun compileStatement(sql:String)=Statement(connection.prepareStatement(sql))
    fun execSQL(sql:String,args:Array<out Any?>) {
        connection.prepareStatement(sql).use { s ->
            args.forEachIndexed { i,v -> s.setObject(i+1,v) }
            s.execute()
        }
    }
    fun rawQuery(sql:String,args:Array<String>?) : Cursor {
        val s=connection.prepareStatement(sql)
        args?.forEachIndexed { i,v -> s.setString(i+1,v) }
        return Cursor(s,s.executeQuery())
    }
    class Cursor(private val s:PreparedStatement,private val rows:ResultSet):AutoCloseable {
        fun moveToFirst()=rows.next()
        fun moveToNext()=rows.next()
        fun getLong(i:Int)=rows.getLong(i+1)
        fun getInt(i:Int)=rows.getInt(i+1)
        fun getString(i:Int):String=rows.getString(i+1)
        override fun close()=s.close()
    }
}
