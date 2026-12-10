package cn.hanzh.hanzh_translator

import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import android.os.Handler
import android.os.Looper
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.BufferedOutputStream
import java.io.FileOutputStream
import java.io.RandomAccessFile
import java.nio.ByteBuffer
import java.nio.ByteOrder

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "hanzh/native").setMethodCallHandler { call, result ->
            when (call.method) {
                // 앱에 들어 있는 네이티브 실행 파일(번역 엔진) 위치를 Dart 에 알려 준다.
                "nativeLibraryDir" -> result.success(applicationInfo.nativeLibraryDir)
                // 녹음 파일(m4a·mp3 등) → 16kHz 모노 16bit WAV. 오래 걸리므로 다른 스레드에서.
                "decodeAudio" -> {
                    val input = call.argument<String>("in")!!
                    val output = call.argument<String>("out")!!
                    val main = Handler(Looper.getMainLooper())
                    Thread {
                        try {
                            AudioDecoder.toWav16k(input, output)
                            main.post { result.success(null) }
                        } catch (e: Throwable) {
                            main.post { result.error("decode", e.message ?: e.toString(), null) }
                        }
                    }.start()
                }
                else -> result.notImplemented()
            }
        }
    }
}

object AudioDecoder {
    private const val OUT_RATE = 16000

    fun toWav16k(inPath: String, outPath: String) {
        val ex = MediaExtractor()
        ex.setDataSource(inPath)
        val track = (0 until ex.trackCount).firstOrNull {
            ex.getTrackFormat(it).getString(MediaFormat.KEY_MIME)?.startsWith("audio/") == true
        } ?: throw IllegalArgumentException("소리 트랙이 없습니다")
        ex.selectTrack(track)
        val fmt = ex.getTrackFormat(track)
        val codec = MediaCodec.createDecoderByType(fmt.getString(MediaFormat.KEY_MIME)!!)
        codec.configure(fmt, null, null, 0)
        codec.start()

        var rate = fmt.getInteger(MediaFormat.KEY_SAMPLE_RATE)
        var channels = fmt.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
        val out = BufferedOutputStream(FileOutputStream(outPath), 1 shl 16)
        out.write(ByteArray(44))
        var written = 0L
        // 상자 필터로 줄이기: 입력 샘플을 모아 평균 내서 16kHz 한 샘플로.
        var acc = 0.0
        var accN = 0
        var pos = 0.0
        val two = ByteArray(2)

        val info = MediaCodec.BufferInfo()
        var inDone = false
        var outDone = false
        try {
            while (!outDone) {
                if (!inDone) {
                    val i = codec.dequeueInputBuffer(10000)
                    if (i >= 0) {
                        val buf = codec.getInputBuffer(i)!!
                        val n = ex.readSampleData(buf, 0)
                        if (n < 0) {
                            codec.queueInputBuffer(i, 0, 0, 0, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                            inDone = true
                        } else {
                            codec.queueInputBuffer(i, 0, n, ex.sampleTime, 0)
                            ex.advance()
                        }
                    }
                }
                val o = codec.dequeueOutputBuffer(info, 10000)
                if (o == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                    val f = codec.outputFormat
                    rate = f.getInteger(MediaFormat.KEY_SAMPLE_RATE)
                    channels = f.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
                } else if (o >= 0) {
                    val buf = codec.getOutputBuffer(o)!!.order(ByteOrder.LITTLE_ENDIAN)
                    buf.position(info.offset)
                    buf.limit(info.offset + info.size)
                    val pcm = buf.asShortBuffer()
                    val step = rate.toDouble() / OUT_RATE
                    while (pcm.remaining() >= channels) {
                        var v = 0
                        for (c in 0 until channels) v += pcm.get()
                        acc += v.toDouble() / channels
                        accN++
                        pos += 1.0
                        // 8kHz 처럼 낮은 소리는 같은 값을 여러 번 써서 16kHz 로 늘린다.
                        if (pos >= step) {
                            val s = (acc / accN).toInt().coerceIn(-32768, 32767)
                            two[0] = (s and 0xff).toByte()
                            two[1] = ((s shr 8) and 0xff).toByte()
                            while (pos >= step) {
                                pos -= step
                                out.write(two)
                                written += 2
                            }
                            acc = 0.0
                            accN = 0
                        }
                    }
                    codec.releaseOutputBuffer(o, false)
                    if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) outDone = true
                }
            }
        } finally {
            out.close()
            codec.stop()
            codec.release()
            ex.release()
        }
        if (written == 0L) throw IllegalStateException("소리를 읽지 못했습니다")
        val h = ByteBuffer.allocate(44).order(ByteOrder.LITTLE_ENDIAN)
        h.put("RIFF".toByteArray()).putInt((36 + written).toInt()).put("WAVE".toByteArray())
        h.put("fmt ".toByteArray()).putInt(16).putShort(1).putShort(1).putInt(OUT_RATE).putInt(OUT_RATE * 2)
        h.putShort(2).putShort(16)
        h.put("data".toByteArray()).putInt(written.toInt())
        RandomAccessFile(outPath, "rw").use { it.seek(0); it.write(h.array()) }
    }
}
