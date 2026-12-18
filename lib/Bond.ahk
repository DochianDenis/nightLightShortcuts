#Requires AutoHotkey v2.0

; Microsoft Bond CompactBinary v1 reader/writer and Windows CloudStore envelope codec.
; Matches the verified wire format used by Windows 11 Night Light (builds 26100 / 26300).

class BondType {
    static STOP      := 0
    static STOP_BASE := 1
    static BOOL      := 2
    static UINT8     := 3
    static UINT16    := 4
    static UINT32    := 5
    static UINT64    := 6
    static FLOAT     := 7
    static DOUBLE    := 8
    static STRING    := 9
    static STRUCT    := 10
    static LIST      := 11
    static SET       := 12
    static MAP       := 13
    static INT8      := 14
    static INT16     := 15
    static INT32     := 16
    static INT64     := 17
    static WSTRING   := 18
}

class BondReader {
    __New(bytes) {
        ; bytes: Array of 0..255 integers (1-based)
        this.bytes := bytes
        this.len := bytes.Length
        this.pos := 1
    }

    Remaining() {
        return this.len - this.pos + 1
    }

    ExpectEnd() {
        if (this.pos <= this.len)
            throw ValueError("Trailing bytes in Bond payload at offset " . (this.pos - 1))
    }

    ReadByte() {
        if (this.pos > this.len)
            throw ValueError("Unexpected end of Bond payload")
        b := this.bytes[this.pos]
        this.pos += 1
        return b
    }

    ReadBytes(count) {
        if (count < 0 || this.pos + count - 1 > this.len)
            throw ValueError("Unexpected end of Bond payload reading " . count . " bytes")
        out := []
        out.Capacity := count
        endPos := this.pos + count - 1
        i := this.pos
        while (i <= endPos) {
            out.Push(this.bytes[i])
            i += 1
        }
        this.pos += count
        return out
    }

    ReadMarshaledHeader() {
        b0 := this.ReadByte()
        b1 := this.ReadByte()
        b2 := this.ReadByte()
        b3 := this.ReadByte()
        if (b0 != 0x43 || b1 != 0x42 || b2 != 0x01 || b3 != 0x00)
            throw ValueError(Format("Invalid Bond CB v1 header: {:02X} {:02X} {:02X} {:02X}", b0, b1, b2, b3))
    }

    ReadVarInt() {
        result := 0
        shift := 0
        loop 10 {
            b := this.ReadByte()
            result |= (b & 0x7F) << shift
            if (b < 0x80)
                return result
            shift += 7
        }
        throw ValueError("Bond varint overflow")
    }

    ReadBool() {
        b := this.ReadByte()
        if (b != 0 && b != 1)
            throw ValueError("Invalid Bond bool value: " . b)
        return b != 0
    }

    ReadUInt8() {
        return this.ReadByte()
    }

    ReadInt8() {
        b := this.ReadByte()
        return (b >= 128) ? (b - 256) : b
    }

    ReadUInt16() {
        return this.ReadVarInt() & 0xFFFF
    }

    ReadUInt32() {
        return this.ReadVarInt() & 0xFFFFFFFF
    }

    ReadUInt64() {
        return this.ReadVarInt()
    }

    ReadInt16() {
        u := this.ReadVarInt()
        return BondReader.DecodeZigZag(u)
    }

    ReadInt32() {
        u := this.ReadVarInt()
        return BondReader.DecodeZigZag(u)
    }

    ReadInt64() {
        u := this.ReadVarInt()
        return BondReader.DecodeZigZag(u)
    }

    static DecodeZigZag(u) {
        return (u >>> 1) ^ -(u & 1)
    }

    ReadListHeader() {
        elemType := this.ReadByte() & 0x1F
        count := this.ReadVarInt()
        return { elemType: elemType, count: count }
    }

    ReadMapHeader() {
        keyType := this.ReadByte() & 0x1F
        valType := this.ReadByte() & 0x1F
        count := this.ReadVarInt()
        return { keyType: keyType, valType: valType, count: count }
    }

    ; Reads struct fields until BT_STOP, calling handler(reader, fieldId, bType).
    ReadFields(handler) {
        loop {
            b := this.ReadByte()
            bType := b & 0x1F
            if (bType == BondType.STOP)
                return
            if (bType == BondType.STOP_BASE)
                continue
            idBits := b >> 5
            if (idBits <= 5) {
                fieldId := idBits
            } else if (idBits == 6) {
                fieldId := this.ReadByte()
            } else {
                lo := this.ReadByte()
                hi := this.ReadByte()
                fieldId := lo | (hi << 8)
            }
            handler(this, fieldId, bType)
        }
    }

    ; Captures an unrecognized field's raw encoded value bytes for lossless round-tripping.
    CaptureUnknown(unknowns, fieldId, bType) {
        startPos := this.pos
        this.SkipValue(bType)
        rawLen := this.pos - startPos
        raw := []
        raw.Capacity := rawLen
        i := startPos
        while (i < this.pos) {
            raw.Push(this.bytes[i])
            i += 1
        }
        unknowns.Push({ id: fieldId, type: bType, raw: raw })
    }

    SkipValue(bType) {
        switch bType {
            case BondType.BOOL, BondType.UINT8, BondType.INT8:
                this.ReadByte()
            case BondType.UINT16, BondType.UINT32, BondType.UINT64,
                 BondType.INT16, BondType.INT32, BondType.INT64:
                this.ReadVarInt()
            case BondType.FLOAT:
                this.ReadBytes(4)
            case BondType.DOUBLE:
                this.ReadBytes(8)
            case BondType.STRING:
                len := this.ReadVarInt()
                this.ReadBytes(len)
            case BondType.WSTRING:
                codeUnits := this.ReadVarInt()
                this.ReadBytes(codeUnits * 2)
            case BondType.STRUCT:
                this.ReadFields((r, id, bt) => r.SkipValue(bt))
            case BondType.LIST, BondType.SET:
                hdr := this.ReadListHeader()
                loop hdr.count
                    this.SkipValue(hdr.elemType)
            case BondType.MAP:
                hdr := this.ReadMapHeader()
                loop hdr.count {
                    this.SkipValue(hdr.keyType)
                    this.SkipValue(hdr.valType)
                }
            default:
                throw ValueError("Unsupported Bond type ID: " . bType)
        }
    }

    static ExpectType(fieldId, actual, expected) {
        if (actual != expected)
            throw ValueError("Bond field " . fieldId . " has type " . actual . ", expected " . expected)
    }

    static SortUnknowns(unknowns) {
        ; Insertion sort by ascending field ID (typically 0-2 elements).
        n := unknowns.Length
        i := 2
        while (i <= n) {
            item := unknowns[i]
            j := i - 1
            while (j >= 1 && unknowns[j].id > item.id) {
                unknowns[j + 1] := unknowns[j]
                j -= 1
            }
            unknowns[j + 1] := item
            i += 1
        }
        return unknowns
    }
}

class BondWriter {
    __New() {
        this.bytes := []
    }

    WriteByte(b) {
        this.bytes.Push(b & 0xFF)
    }

    WriteBytes(arr) {
        for b in arr
            this.bytes.Push(b & 0xFF)
    }

    WriteMarshaledHeader() {
        this.bytes.Push(0x43, 0x42, 0x01, 0x00)
    }

    WriteFieldHeader(fieldId, bType) {
        t := bType & 0x1F
        if (fieldId <= 5) {
            this.WriteByte((fieldId << 5) | t)
        } else if (fieldId <= 255) {
            this.WriteByte(0xC0 | t)
            this.WriteByte(fieldId & 0xFF)
        } else {
            this.WriteByte(0xE0 | t)
            this.WriteByte(fieldId & 0xFF)
            this.WriteByte((fieldId >> 8) & 0xFF)
        }
    }

    WriteVarInt(value) {
        v := value
        loop {
            b := v & 0x7F
            v := v >>> 7
            if (v != 0)
                b |= 0x80
            this.WriteByte(b)
            if (v == 0)
                break
        }
    }

    WriteBool(value) {
        this.WriteByte(value ? 1 : 0)
    }

    WriteInt8(value) {
        this.WriteByte(value & 0xFF)
    }

    WriteUInt64(value) {
        this.WriteVarInt(value)
    }

    WriteInt16(value) {
        u := ((value << 1) ^ (value >> 15)) & 0xFFFF
        this.WriteVarInt(u)
    }

    WriteInt32(value) {
        u := ((value << 1) ^ (value >> 31)) & 0xFFFFFFFF
        this.WriteVarInt(u)
    }

    WriteListHeader(elemType, count) {
        this.WriteByte(elemType & 0x1F)
        this.WriteVarInt(count)
    }

    WriteStruct(unknowns, bodyFn) {
        sw := BondStructWriter(this, unknowns)
        bodyFn(sw)
        sw.Finish()
    }

    ToBytes() {
        return this.bytes
    }
}

class BondStructWriter {
    __New(writer, unknowns) {
        this.writer := writer
        this.unknowns := unknowns
        this.uIdx := 1
    }

    FlushBefore(fieldId) {
        while (this.uIdx <= this.unknowns.Length && this.unknowns[this.uIdx].id < fieldId) {
            u := this.unknowns[this.uIdx]
            this.writer.WriteFieldHeader(u.id, u.type)
            this.writer.WriteBytes(u.raw)
            this.uIdx += 1
        }
    }

    Bool(fieldId, value) {
        this.FlushBefore(fieldId)
        this.writer.WriteFieldHeader(fieldId, BondType.BOOL)
        this.writer.WriteBool(value)
    }

    Int8(fieldId, value) {
        this.FlushBefore(fieldId)
        this.writer.WriteFieldHeader(fieldId, BondType.INT8)
        this.writer.WriteInt8(value)
    }

    Int16(fieldId, value) {
        this.FlushBefore(fieldId)
        this.writer.WriteFieldHeader(fieldId, BondType.INT16)
        this.writer.WriteInt16(value)
    }

    Int32(fieldId, value) {
        this.FlushBefore(fieldId)
        this.writer.WriteFieldHeader(fieldId, BondType.INT32)
        this.writer.WriteInt32(value)
    }

    UInt64(fieldId, value) {
        this.FlushBefore(fieldId)
        this.writer.WriteFieldHeader(fieldId, BondType.UINT64)
        this.writer.WriteUInt64(value)
    }

    Field(fieldId, bType, writeFn) {
        this.FlushBefore(fieldId)
        this.writer.WriteFieldHeader(fieldId, bType)
        writeFn(this.writer)
    }

    Finish() {
        while (this.uIdx <= this.unknowns.Length) {
            u := this.unknowns[this.uIdx]
            this.writer.WriteFieldHeader(u.id, u.type)
            this.writer.WriteBytes(u.raw)
            this.uIdx += 1
        }
        this.writer.WriteByte(BondType.STOP)
    }
}

; Outer CloudStore envelope wrapping Night Light settings and state payloads.
class CloudStoreEnvelope {
    static OUTER_CONTAINER    := 1
    static CONTAINER_MODIFIED := 0
    static CONTAINER_WRAPPER  := 1
    static WRAPPER_PAYLOAD    := 1
    static MIN_STEP_SECS      := 2

    __New(modified, outerUnknowns, containerUnknowns, wrapperUnknowns) {
        this.modified := modified
        this.outerUnknowns := outerUnknowns
        this.containerUnknowns := containerUnknowns
        this.wrapperUnknowns := wrapperUnknowns
    }

    ; Returns { envelope: CloudStoreEnvelope, payload: Array<byte> }
    static Decode(bytes) {
        reader := BondReader(bytes)
        reader.ReadMarshaledHeader()

        outerUnknowns := []
        container := ""
        reader.ReadFields(ReadOuterField)
        reader.ExpectEnd()

        if (!IsObject(container))
            throw ValueError("Missing CloudStore outer container field")

        BondReader.SortUnknowns(outerUnknowns)
        env := CloudStoreEnvelope(
            container.modified,
            outerUnknowns,
            container.unknowns,
            container.wrapperUnknowns
        )
        return { envelope: env, payload: container.payload }

        ReadOuterField(r, id, bt) {
            if (id == CloudStoreEnvelope.OUTER_CONTAINER) {
                BondReader.ExpectType(id, bt, BondType.STRUCT)
                container := CloudStoreEnvelope._ReadContainer(r)
            } else {
                r.CaptureUnknown(outerUnknowns, id, bt)
            }
        }
    }

    static _ReadContainer(reader) {
        hasModified := false
        modified := 0
        wrapper := ""
        unknowns := []

        reader.ReadFields(ReadContainerField)

        if (!hasModified)
            throw ValueError("Missing CloudStore modified timestamp field")
        if (!IsObject(wrapper))
            throw ValueError("Missing CloudStore data wrapper field")

        BondReader.SortUnknowns(unknowns)
        return {
            modified: modified,
            payload: wrapper.payload,
            unknowns: unknowns,
            wrapperUnknowns: wrapper.unknowns
        }

        ReadContainerField(r, id, bt) {
            if (id == CloudStoreEnvelope.CONTAINER_MODIFIED) {
                BondReader.ExpectType(id, bt, BondType.UINT64)
                modified := r.ReadUInt64()
                hasModified := true
            } else if (id == CloudStoreEnvelope.CONTAINER_WRAPPER) {
                BondReader.ExpectType(id, bt, BondType.STRUCT)
                wrapper := CloudStoreEnvelope._ReadWrapper(r)
            } else {
                r.CaptureUnknown(unknowns, id, bt)
            }
        }
    }

    static _ReadWrapper(reader) {
        payload := ""
        unknowns := []

        reader.ReadFields(ReadWrapperField)

        if (!IsObject(payload))
            throw ValueError("Missing CloudStore inner payload list field")

        BondReader.SortUnknowns(unknowns)
        return { payload: payload, unknowns: unknowns }

        ReadWrapperField(r, id, bt) {
            if (id == CloudStoreEnvelope.WRAPPER_PAYLOAD) {
                BondReader.ExpectType(id, bt, BondType.LIST)
                hdr := r.ReadListHeader()
                BondReader.ExpectType(id, hdr.elemType, BondType.INT8)
                payload := r.ReadBytes(hdr.count)
            } else {
                r.CaptureUnknown(unknowns, id, bt)
            }
        }
    }

    ; Advances timestamp to max(nowUnix, stored + stepSecs, atLeast).
    Stamp(nowUnix, stepSecs := 2, atLeast := 0) {
        nextTs := this.modified + stepSecs
        if (nowUnix > nextTs)
            nextTs := nowUnix
        if (atLeast > nextTs)
            nextTs := atLeast
        this.modified := nextTs
        return nextTs
    }

    Encode(payloadBytes) {
        writer := BondWriter()
        writer.WriteMarshaledHeader()
        writer.WriteStruct(this.outerUnknowns, WriteOuter)
        return writer.ToBytes()

        WriteOuter(outer) {
            outer.Field(CloudStoreEnvelope.OUTER_CONTAINER, BondType.STRUCT, WriteContainer)
        }

        WriteContainer(w) {
            w.WriteStruct(this.containerUnknowns, WriteContainerFields)
        }

        WriteContainerFields(c) {
            c.UInt64(CloudStoreEnvelope.CONTAINER_MODIFIED, this.modified)
            c.Field(CloudStoreEnvelope.CONTAINER_WRAPPER, BondType.STRUCT, WriteWrapper)
        }

        WriteWrapper(w) {
            w.WriteStruct(this.wrapperUnknowns, WriteWrapperFields)
        }

        WriteWrapperFields(wr) {
            wr.Field(CloudStoreEnvelope.WRAPPER_PAYLOAD, BondType.LIST, WritePayload)
        }

        WritePayload(w) {
            w.WriteListHeader(BondType.INT8, payloadBytes.Length)
            w.WriteBytes(payloadBytes)
        }
    }

    ; Reads the Unix timestamp from a CloudStore Cloud record (Field 1: BT_UINT64).
    ; Returns 0 if unreadable.
    static DecodeCloudRecordTimestamp(bytes) {
        try {
            reader := BondReader(bytes)
            reader.ReadMarshaledHeader()
            ts := 0
            reader.ReadFields(ReadCloudField)
            return ts
        } catch {
            return 0
        }

        ReadCloudField(r, id, bt) {
            if (id == 1 && bt == BondType.UINT64)
                ts := r.ReadUInt64()
            else
                r.SkipValue(bt)
        }
    }
}
