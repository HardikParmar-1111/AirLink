package com.airlink.mobile.streaming

import android.Manifest
import android.annotation.SuppressLint
import android.content.Context
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.ImageFormat
import android.graphics.Matrix
import android.graphics.Rect
import android.graphics.YuvImage
import android.hardware.camera2.CameraCaptureSession
import android.hardware.camera2.CameraCharacteristics
import android.hardware.camera2.CameraDevice
import android.hardware.camera2.CameraManager
import android.media.Image
import android.media.ImageReader
import android.os.Handler
import android.os.HandlerThread
import android.util.Base64
import android.util.Log
import androidx.core.content.ContextCompat
import com.airlink.mobile.network.AirLinkWebSocketManager
import java.io.ByteArrayOutputStream

/**
 * Streams Android camera frames over the AirLink WebSocket to the Mac Continuity Camera window
 * using Camera2 + YUV -> JPEG compression (~15fps, 640x480).
 */
object ContinuityCameraManager {
    private const val TAG = "ContinuityCamera"
    private const val FRAME_WIDTH = 640
    private const val FRAME_HEIGHT = 480
    private const val MIN_FRAME_INTERVAL_MS = 65L

    private var cameraThread: HandlerThread? = null
    private var cameraHandler: Handler? = null
    private var cameraDevice: CameraDevice? = null
    private var captureSession: CameraCaptureSession? = null
    private var imageReader: ImageReader? = null
    private var useFrontCamera: Boolean = false
    private var sensorOrientation: Int = 90
    @Volatile private var isRunning = false
    @Volatile private var lastSentMs = 0L

    fun hasCameraPermission(context: Context): Boolean {
        return ContextCompat.checkSelfPermission(context, Manifest.permission.CAMERA) ==
            PackageManager.PERMISSION_GRANTED
    }

    @SuppressLint("MissingPermission")
    fun start(context: Context) {
        if (!hasCameraPermission(context)) {
            Log.w(TAG, "Cannot start Continuity Camera: CAMERA permission missing")
            return
        }
        stop()

        val appCtx = context.applicationContext
        val thread = HandlerThread("AirLinkCameraThread").apply { start() }
        val handler = Handler(thread.looper)
        cameraThread = thread
        cameraHandler = handler
        isRunning = true

        val manager = appCtx.getSystemService(Context.CAMERA_SERVICE) as CameraManager
        val targetFacing = if (useFrontCamera) {
            CameraCharacteristics.LENS_FACING_FRONT
        } else {
            CameraCharacteristics.LENS_FACING_BACK
        }

        val cameraId = manager.cameraIdList.firstOrNull { id ->
            val chars = manager.getCameraCharacteristics(id)
            chars.get(CameraCharacteristics.LENS_FACING) == targetFacing
        } ?: manager.cameraIdList.firstOrNull()

        if (cameraId == null) {
            Log.e(TAG, "No camera found on device")
            stop()
            return
        }

        val chars = manager.getCameraCharacteristics(cameraId)
        sensorOrientation = chars.get(CameraCharacteristics.SENSOR_ORIENTATION) ?: 90

        val reader = ImageReader.newInstance(FRAME_WIDTH, FRAME_HEIGHT, ImageFormat.YUV_420_888, 2)
        reader.setOnImageAvailableListener({ imgReader ->
            val image = imgReader.acquireLatestImage() ?: return@setOnImageAvailableListener
            try {
                val now = System.currentTimeMillis()
                if (isRunning && now - lastSentMs >= MIN_FRAME_INTERVAL_MS) {
                    lastSentMs = now
                    encodeAndSend(image)
                }
            } catch (t: Throwable) {
                Log.w(TAG, "Frame encode error: ${t.message}")
            } finally {
                image.close()
            }
        }, handler)
        imageReader = reader

        try {
            manager.openCamera(cameraId, object : CameraDevice.StateCallback() {
                override fun onOpened(camera: CameraDevice) {
                    cameraDevice = camera
                    createCaptureSession(camera, reader, handler)
                }

                override fun onDisconnected(camera: CameraDevice) {
                    camera.close()
                    stop()
                }

                override fun onError(camera: CameraDevice, error: Int) {
                    Log.e(TAG, "CameraDevice error: $error")
                    camera.close()
                    stop()
                }
            }, handler)
        } catch (t: Throwable) {
            Log.e(TAG, "openCamera failed: ${t.message}", t)
            stop()
        }
    }

    fun flip(context: Context) {
        useFrontCamera = !useFrontCamera
        if (isRunning) {
            start(context)
        }
    }

    fun stop() {
        isRunning = false
        try { captureSession?.close() } catch (_: Throwable) {}
        captureSession = null
        try { cameraDevice?.close() } catch (_: Throwable) {}
        cameraDevice = null
        try { imageReader?.close() } catch (_: Throwable) {}
        imageReader = null
        try { cameraThread?.quitSafely() } catch (_: Throwable) {}
        cameraThread = null
        cameraHandler = null
    }

    private fun createCaptureSession(
        camera: CameraDevice,
        reader: ImageReader,
        handler: Handler
    ) {
        try {
            val requestBuilder = camera.createCaptureRequest(CameraDevice.TEMPLATE_PREVIEW).apply {
                addTarget(reader.surface)
            }
            @Suppress("DEPRECATION")
            camera.createCaptureSession(
                listOf(reader.surface),
                object : CameraCaptureSession.StateCallback() {
                    override fun onConfigured(session: CameraCaptureSession) {
                        if (!isRunning) return
                        captureSession = session
                        try {
                            session.setRepeatingRequest(requestBuilder.build(), null, handler)
                        } catch (t: Throwable) {
                            Log.w(TAG, "setRepeatingRequest failed: ${t.message}")
                        }
                    }

                    override fun onConfigureFailed(session: CameraCaptureSession) {
                        Log.e(TAG, "CameraCaptureSession configure failed")
                    }
                },
                handler
            )
        } catch (t: Throwable) {
            Log.e(TAG, "createCaptureSession failed: ${t.message}", t)
        }
    }

    private fun encodeAndSend(image: Image) {
        val nv21 = yuv420ToNv21(image)
        val yuvImage = YuvImage(nv21, ImageFormat.NV21, image.width, image.height, null)
        val rawJpegOut = ByteArrayOutputStream()
        yuvImage.compressToJpeg(Rect(0, 0, image.width, image.height), 60, rawJpegOut)
        val rawBytes = rawJpegOut.toByteArray()

        val finalBytes = if (sensorOrientation != 0) {
            val bmp = BitmapFactory.decodeByteArray(rawBytes, 0, rawBytes.size) ?: return
            val matrix = Matrix().apply {
                postRotate(sensorOrientation.toFloat())
                if (useFrontCamera) {
                    postScale(-1f, 1f)
                }
            }
            val rotated = Bitmap.createBitmap(bmp, 0, 0, bmp.width, bmp.height, matrix, true)
            bmp.recycle()
            val rotatedOut = ByteArrayOutputStream()
            rotated.compress(Bitmap.CompressFormat.JPEG, 60, rotatedOut)
            rotated.recycle()
            rotatedOut.toByteArray()
        } else {
            rawBytes
        }

        val b64 = Base64.encodeToString(finalBytes, Base64.NO_WRAP)
        AirLinkWebSocketManager.sendCameraFrame(b64)
    }

    private fun yuv420ToNv21(image: Image): ByteArray {
        val width = image.width
        val height = image.height
        val ySize = width * height
        val uvSize = width * height / 4
        val nv21 = ByteArray(ySize + uvSize * 2)

        val yBuffer = image.planes[0].buffer
        val uBuffer = image.planes[1].buffer
        val vBuffer = image.planes[2].buffer

        var rowStride = image.planes[0].rowStride
        var pos = 0
        if (rowStride == width) {
            yBuffer.get(nv21, 0, ySize)
            pos = ySize
        } else {
            var yBufferPos = -rowStride.toLong()
            for (row in 0 until height) {
                yBufferPos += rowStride
                yBuffer.position(yBufferPos.toInt())
                yBuffer.get(nv21, pos, width)
                pos += width
            }
        }

        rowStride = image.planes[2].rowStride
        val pixelStride = image.planes[2].pixelStride
        if (pixelStride == 2 && rowStride == width && uBuffer.get(0) == vBuffer.get(1)) {
            vBuffer.get(nv21, ySize, uvSize * 2 - 1)
            return nv21
        }

        val vBytes = ByteArray(vBuffer.remaining())
        val uBytes = ByteArray(uBuffer.remaining())
        vBuffer.get(vBytes)
        uBuffer.get(uBytes)

        var uvPos = ySize
        for (row in 0 until height / 2) {
            for (col in 0 until width / 2) {
                val idx = row * rowStride + col * pixelStride
                if (idx < vBytes.size && idx < uBytes.size && uvPos + 1 < nv21.size) {
                    nv21[uvPos++] = vBytes[idx]
                    nv21[uvPos++] = uBytes[idx]
                }
            }
        }
        return nv21
    }
}
