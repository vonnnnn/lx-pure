package com.lxpure.music.ui.report

import kotlin.math.abs

/**
 * Pure-Kotlin ISO/IEC 18004 Byte-Mode QR Code encoder (Versions 1–6, ECC Level M).
 * Produces crisp, deterministic scannable matrices with zero external dependencies.
 */
internal class QrCodeMatrix(
    val version: Int,
    val size: Int,
    val maskPattern: Int,
    private val modules: Array<BooleanArray>
) {
    fun isDark(x: Int, y: Int): Boolean {
        if (x !in 0 until size || y !in 0 until size) return false
        return modules[y][x]
    }

    companion object {
        // ISO/IEC 18004 ECC Level M specification for Versions 1–6
        internal data class VersionSpec(
            val version: Int,
            val totalCodewords: Int,
            val dataCodewords: Int,
            val ecCodewordsPerBlock: Int,
            val numBlocks: Int,
            val remainderBits: Int,
            val alignmentCenters: IntArray
        ) {
            val size: Int get() = 17 + 4 * version
            val dataCodewordsPerBlock: Int get() = dataCodewords / numBlocks
        }

        internal val VERSION_SPECS_M: List<VersionSpec> = listOf(
            VersionSpec(1, 26, 16, 10, 1, 0, intArrayOf()),
            VersionSpec(2, 44, 28, 16, 1, 7, intArrayOf(6, 18)),
            VersionSpec(3, 70, 44, 26, 1, 7, intArrayOf(6, 22)),
            VersionSpec(4, 100, 64, 18, 2, 7, intArrayOf(6, 26)),
            VersionSpec(5, 134, 86, 24, 2, 7, intArrayOf(6, 30)),
            VersionSpec(6, 172, 108, 16, 4, 7, intArrayOf(6, 34))
        )

        private const val ECC_FORMAT_BITS_M = 0b00 // ISO/IEC 18004 Table 12: M = 00
        private const val FORMAT_POLY = 0x537
        private const val FORMAT_MASK = 0x5412

        // GF(256) with primitive polynomial 0x11D (x^8 + x^4 + x^3 + x^2 + 1)
        internal val gfExp = IntArray(512)
        internal val gfLog = IntArray(256)

        init {
            var x = 1
            for (i in 0 until 255) {
                gfExp[i] = x
                gfLog[x] = i
                x = x shl 1
                if (x >= 256) x = x xor 0x11D
            }
            for (i in 255 until 512) {
                gfExp[i] = gfExp[i - 255]
            }
        }

        internal fun gfMul(a: Int, b: Int): Int {
            if (a == 0 || b == 0) return 0
            return gfExp[gfLog[a and 0xFF] + gfLog[b and 0xFF]]
        }

        fun encode(text: String): QrCodeMatrix {
            val payload = text.toByteArray(Charsets.UTF_8)
            // Byte mode in Versions 1..6 uses 4-bit mode + 8-bit length + 8 * payload.size bits
            val requiredDataBits = 4 + 8 + payload.size * 8
            val spec = VERSION_SPECS_M.firstOrNull { requiredDataBits <= it.dataCodewords * 8 }
                ?: error("QR payload too long for Versions 1–6 ECC-M: ${payload.size} bytes")

            val dataCodewords = buildByteModeDataCodewords(payload, spec.dataCodewords)
            val finalBits = interleaveWithReedSolomon(dataCodewords, spec)

            val size = spec.size
            val baseModules = Array(size) { BooleanArray(size) }
            val isFunction = Array(size) { BooleanArray(size) }

            placeFunctionPatterns(baseModules, isFunction, spec)
            placeDataBits(baseModules, isFunction, finalBits, size)

            var bestMask = 0
            var bestPenalty = Int.MAX_VALUE
            var bestGrid: Array<BooleanArray>? = null

            for (mask in 0..7) {
                val candidate = Array(size) { y -> baseModules[y].copyOf() }
                applyMask(candidate, isFunction, mask, size)
                drawFormatBits(candidate, computeFormatBits(mask), size)
                val penalty = evaluatePenalty(candidate, size)
                if (penalty < bestPenalty) {
                    bestPenalty = penalty
                    bestMask = mask
                    bestGrid = candidate
                }
            }

            return QrCodeMatrix(
                version = spec.version,
                size = size,
                maskPattern = bestMask,
                modules = bestGrid!!
            )
        }

        internal fun computeFormatBits(maskPattern: Int): Int {
            val data5 = ((ECC_FORMAT_BITS_M and 0x3) shl 3) or (maskPattern and 0x7)
            var rem = data5 shl 10
            for (i in 4 downTo 0) {
                if (((rem ushr (i + 10)) and 1) != 0) {
                    rem = rem xor (FORMAT_POLY shl i)
                }
            }
            return ((data5 shl 10) or rem) xor FORMAT_MASK
        }

        internal fun reedSolomonRemainder(data: ByteArray, ecCount: Int): ByteArray {
            val gen = computeGeneratorPoly(ecCount)
            val rem = IntArray(ecCount)
            for (rawByte in data) {
                val factor = (rawByte.toInt() and 0xFF) xor rem[0]
                for (j in 0 until ecCount - 1) {
                    rem[j] = rem[j + 1]
                }
                rem[ecCount - 1] = 0
                if (factor != 0) {
                    for (j in 0 until ecCount) {
                        rem[j] = rem[j] xor gfMul(gen[j + 1], factor)
                    }
                }
            }
            return ByteArray(ecCount) { rem[it].toByte() }
        }

        private fun computeGeneratorPoly(degree: Int): IntArray {
            var poly = intArrayOf(1)
            for (i in 0 until degree) {
                val root = gfExp[i]
                val next = IntArray(poly.size + 1)
                for (j in poly.indices) {
                    next[j] = next[j] xor poly[j]
                    next[j + 1] = next[j + 1] xor gfMul(poly[j], root)
                }
                poly = next
            }
            return poly
        }

        private fun buildByteModeDataCodewords(payload: ByteArray, targetBytes: Int): ByteArray {
            val bits = ArrayList<Boolean>(targetBytes * 8)

            fun appendBits(value: Int, bitCount: Int) {
                for (i in (bitCount - 1) downTo 0) {
                    bits.add(((value ushr i) and 1) != 0)
                }
            }

            // Mode indicator: Byte mode (0100)
            appendBits(0b0100, 4)
            // Character count indicator (8 bits for Versions 1–9)
            appendBits(payload.size, 8)
            // Payload bytes
            for (b in payload) {
                appendBits(b.toInt() and 0xFF, 8)
            }
            // Terminator (up to 4 zero bits)
            val maxBits = targetBytes * 8
            val terminatorBits = minOf(4, maxBits - bits.size)
            repeat(terminatorBits) { bits.add(false) }
            // Pad to byte boundary
            val padZeroBits = (8 - (bits.size % 8)) % 8
            repeat(padZeroBits) { bits.add(false) }

            val out = ByteArray(targetBytes)
            val dataByteLen = bits.size / 8
            for (i in 0 until dataByteLen) {
                var v = 0
                for (b in 0 until 8) {
                    v = (v shl 1) or if (bits[i * 8 + b]) 1 else 0
                }
                out[i] = v.toByte()
            }
            // Pad alternating 0xEC / 0x11 codewords
            var padToggle = true
            for (i in dataByteLen until targetBytes) {
                out[i] = (if (padToggle) 0xEC else 0x11).toByte()
                padToggle = !padToggle
            }
            return out
        }

        private fun interleaveWithReedSolomon(data: ByteArray, spec: VersionSpec): BooleanArray {
            val blocks = spec.numBlocks
            val dataPerBlock = spec.dataCodewordsPerBlock
            val ecPerBlock = spec.ecCodewordsPerBlock

            val dataBlocks = Array(blocks) { b ->
                data.copyOfRange(b * dataPerBlock, (b + 1) * dataPerBlock)
            }
            val eccBlocks = Array(blocks) { b ->
                reedSolomonRemainder(dataBlocks[b], ecPerBlock)
            }

            val totalBits = spec.totalCodewords * 8 + spec.remainderBits
            val out = BooleanArray(totalBits)
            var bitIdx = 0

            fun writeByte(raw: Byte) {
                val v = raw.toInt() and 0xFF
                for (shift in 7 downTo 0) {
                    out[bitIdx++] = ((v ushr shift) and 1) != 0
                }
            }

            for (i in 0 until dataPerBlock) {
                for (b in 0 until blocks) {
                    writeByte(dataBlocks[b][i])
                }
            }
            for (i in 0 until ecPerBlock) {
                for (b in 0 until blocks) {
                    writeByte(eccBlocks[b][i])
                }
            }
            // Remaining bits stay false (0)
            return out
        }

        private fun placeFunctionPatterns(
            modules: Array<BooleanArray>,
            isFunction: Array<BooleanArray>,
            spec: VersionSpec
        ) {
            val size = spec.size

            // 1. Three 7x7 Finder Patterns + 1-module white separators
            val finderOrigins = arrayOf(0 to 0, (size - 7) to 0, 0 to (size - 7))
            for ((ox, oy) in finderOrigins) {
                for (dy in -1..7) {
                    for (dx in -1..7) {
                        val x = ox + dx
                        val y = oy + dy
                        if (x in 0 until size && y in 0 until size) {
                            val inFinder = dx in 0..6 && dy in 0..6
                            val dark = inFinder && (
                                dx == 0 || dx == 6 || dy == 0 || dy == 6 ||
                                    (dx in 2..4 && dy in 2..4)
                                )
                            modules[y][x] = dark
                            isFunction[y][x] = true
                        }
                    }
                }
            }

            // 2. Timing Patterns (row 6 & col 6)
            for (i in 8 until size - 8) {
                val dark = (i % 2) == 0
                modules[6][i] = dark
                isFunction[6][i] = true
                modules[i][6] = dark
                isFunction[i][6] = true
            }

            // 3. Alignment Patterns (skip corners overlapping finder patterns)
            val centers = spec.alignmentCenters
            for (cy in centers) {
                for (cx in centers) {
                    val overlapsFinder =
                        (cx == 6 && cy == 6) ||
                            (cx == 6 && cy == size - 7) ||
                            (cx == size - 7 && cy == 6)
                    if (overlapsFinder) continue
                    for (dy in -2..2) {
                        for (dx in -2..2) {
                            val x = cx + dx
                            val y = cy + dy
                            modules[y][x] = maxOf(abs(dx), abs(dy)) != 1
                            isFunction[y][x] = true
                        }
                    }
                }
            }

            // 4. Reserve Format Info areas + Dark Module at (8, 4 * version + 9)
            for (i in 0..8) {
                isFunction[8][i] = true
                isFunction[i][8] = true
            }
            for (i in (size - 8) until size) {
                isFunction[8][i] = true
            }
            for (i in (size - 7) until size) {
                isFunction[i][8] = true
            }
            // Mandatory dark module
            modules[size - 8][8] = true
            isFunction[size - 8][8] = true
        }

        private fun placeDataBits(
            modules: Array<BooleanArray>,
            isFunction: Array<BooleanArray>,
            bits: BooleanArray,
            size: Int
        ) {
            var bitIdx = 0
            var upward = true
            var right = size - 1
            while (right >= 1) {
                if (right == 6) right = 5 // Skip vertical timing column
                for (step in 0 until size) {
                    val y = if (upward) size - 1 - step else step
                    for (dx in 0..1) {
                        val x = right - dx
                        if (!isFunction[y][x]) {
                            modules[y][x] = if (bitIdx < bits.size) bits[bitIdx++] else false
                        }
                    }
                }
                upward = !upward
                right -= 2
            }
        }

        internal fun maskCondition(mask: Int, x: Int, y: Int): Boolean = when (mask) {
            0 -> (y + x) % 2 == 0
            1 -> y % 2 == 0
            2 -> x % 3 == 0
            3 -> (y + x) % 3 == 0
            4 -> (y / 2 + x / 3) % 2 == 0
            5 -> (y * x) % 2 + (y * x) % 3 == 0
            6 -> ((y * x) % 2 + (y * x) % 3) % 2 == 0
            7 -> ((y + x) % 2 + (y * x) % 3) % 2 == 0
            else -> false
        }

        private fun applyMask(
            modules: Array<BooleanArray>,
            isFunction: Array<BooleanArray>,
            mask: Int,
            size: Int
        ) {
            for (y in 0 until size) {
                for (x in 0 until size) {
                    if (!isFunction[y][x] && maskCondition(mask, x, y)) {
                        modules[y][x] = !modules[y][x]
                    }
                }
            }
        }

        private fun drawFormatBits(modules: Array<BooleanArray>, formatBits: Int, size: Int) {
            // Copy 1 (around top-left finder: bits 0..5 col 8, bit 6 (8,7), bit 7 (8,8), bit 8 (7,8), bits 9..14 row 8)
            for (i in 0..5) {
                modules[i][8] = ((formatBits ushr i) and 1) != 0
            }
            modules[7][8] = ((formatBits ushr 6) and 1) != 0
            modules[8][8] = ((formatBits ushr 7) and 1) != 0
            modules[8][7] = ((formatBits ushr 8) and 1) != 0
            for (i in 9..14) {
                modules[8][14 - i] = ((formatBits ushr i) and 1) != 0
            }

            // Copy 2 (top-right horizontal bits 0..7, bottom-left vertical bits 8..14)
            for (i in 0..7) {
                modules[8][size - 1 - i] = ((formatBits ushr i) and 1) != 0
            }
            for (i in 8..14) {
                modules[size - 15 + i][8] = ((formatBits ushr i) and 1) != 0
            }
            // Mandatory dark module
            modules[size - 8][8] = true
        }

        private fun evaluatePenalty(modules: Array<BooleanArray>, size: Int): Int {
            var penalty = 0

            // Rule 1: Adjacent modules in row/column in same color (>= 5)
            for (y in 0 until size) {
                var runColor = modules[y][0]
                var runLen = 1
                for (x in 1 until size) {
                    if (modules[y][x] == runColor) {
                        runLen++
                    } else {
                        if (runLen >= 5) penalty += 3 + (runLen - 5)
                        runColor = modules[y][x]
                        runLen = 1
                    }
                }
                if (runLen >= 5) penalty += 3 + (runLen - 5)
            }
            for (x in 0 until size) {
                var runColor = modules[0][x]
                var runLen = 1
                for (y in 1 until size) {
                    if (modules[y][x] == runColor) {
                        runLen++
                    } else {
                        if (runLen >= 5) penalty += 3 + (runLen - 5)
                        runColor = modules[y][x]
                        runLen = 1
                    }
                }
                if (runLen >= 5) penalty += 3 + (runLen - 5)
            }

            // Rule 2: 2x2 blocks of same color
            for (y in 0 until size - 1) {
                for (x in 0 until size - 1) {
                    val c = modules[y][x]
                    if (modules[y][x + 1] == c && modules[y + 1][x] == c && modules[y + 1][x + 1] == c) {
                        penalty += 3
                    }
                }
            }

            // Rule 3: Finder-like 1:1:3:1:1 patterns with 4 light modules on either side
            val patA = booleanArrayOf(true, false, true, true, true, false, true, false, false, false, false)
            val patB = booleanArrayOf(false, false, false, false, true, false, true, true, true, false, true)
            for (y in 0 until size) {
                for (x in 0..(size - 11)) {
                    var matchA = true
                    var matchB = true
                    for (k in 0 until 11) {
                        val v = modules[y][x + k]
                        if (v != patA[k]) matchA = false
                        if (v != patB[k]) matchB = false
                    }
                    if (matchA || matchB) penalty += 40
                }
            }
            for (x in 0 until size) {
                for (y in 0..(size - 11)) {
                    var matchA = true
                    var matchB = true
                    for (k in 0 until 11) {
                        val v = modules[y + k][x]
                        if (v != patA[k]) matchA = false
                        if (v != patB[k]) matchB = false
                    }
                    if (matchA || matchB) penalty += 40
                }
            }

            // Rule 4: Balance of dark modules
            var darkCount = 0
            for (y in 0 until size) {
                for (x in 0 until size) {
                    if (modules[y][x]) darkCount++
                }
            }
            val total = size * size
            val k = abs(darkCount * 20 - total * 10) / total
            penalty += k * 10

            return penalty
        }
    }
}
