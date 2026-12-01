// Command blevectors prints test vectors for the watch's Bluetooth key code
// (watch/test/BleTest.mc). It uses Tesla's official protobuf definitions and
// first checks itself against the worked example in Tesla's protocol spec
// (github.com/teslamotors/vehicle-command/blob/main/pkg/protocol/protocol.md),
// so the watch is compared against bytes that are known to be right.
//
//	go run ./cmd/blevectors
package main

import (
	"bytes"
	"crypto/aes"
	"crypto/cipher"
	"crypto/ecdh"
	"crypto/hmac"
	"crypto/sha1" //nolint:gosec // Tesla's protocol derives the session key with SHA-1
	"crypto/sha256"
	"encoding/binary"
	"encoding/hex"
	"fmt"
	"os"

	"google.golang.org/protobuf/proto"

	"github.com/teslamotors/vehicle-command/pkg/protocol/protobuf/errors"
	"github.com/teslamotors/vehicle-command/pkg/protocol/protobuf/keys"
	"github.com/teslamotors/vehicle-command/pkg/protocol/protobuf/signatures"
	universal "github.com/teslamotors/vehicle-command/pkg/protocol/protobuf/universalmessage"
	"github.com/teslamotors/vehicle-command/pkg/protocol/protobuf/vcsec"
)

// Values from Tesla's protocol spec (protocol.md, "Example").
const (
	clientPriv  = "2538cdc29a97c19c1e99a637d6cf4f8c970c118b56ede1e6323e6d162c4b30db"
	vehiclePub  = "04c7a1f47138486aa4729971494878d33b1a24e39571f748a6e16c5955b3d877d3a6aaa0e955166474af5d32c410f439a2234137ad1bb085fd4e8813c958f11d97"
	specK       = "1b2fce19967b79db696f909cff89ea9a"
	specInfoKey = "fceb679ee7bca756fcd441bf238bf2f338629b41d9eb9c67be1b32c9672ce300" // gitleaks:allow (public example key from Tesla's protocol spec)
	vin         = "5YJ30123456789ABC"
	epochHex    = "4c463f9cc0d3d26906e982ed224adde6"
	// HVAC example: metadata, nonce, ciphertext, tag.
	specMeta  = "000105010103021135594a333031323334353637383941424303104c463f9cc0d3d26906e982ed224adde6040400000a5f050400000007070400000002ff"
	specNonce = "dbf79447fa156674dae1caed"
	specPlain = "120452020801"
	specCT    = "38038e8c0f2e"
	specTag   = "c228e0ff64991481db3a7bbc133696c5"
)

func must[T any](v T, err error) T {
	if err != nil {
		fmt.Fprintln(os.Stderr, "error:", err)
		os.Exit(1)
	}
	return v
}

func h(s string) []byte { return must(hex.DecodeString(s)) }

func check(name string, got, want []byte) {
	if !bytes.Equal(got, want) {
		fmt.Fprintf(os.Stderr, "SELF-CHECK FAILED %s\n got  %x\n want %x\n", name, got, want)
		os.Exit(1)
	}
}

type meta struct{ b bytes.Buffer }

func (m *meta) add(tag signatures.Tag, v []byte) {
	if tag < 0 || tag > 255 || len(v) > 255 {
		panic("metadata field too large") // Tesla's TLV format uses 1-byte tag and length
	}
	m.b.WriteByte(byte(tag))    //nolint:gosec // range checked above
	m.b.WriteByte(byte(len(v))) //nolint:gosec // range checked above
	m.b.Write(v)
}

func (m *meta) addU32(tag signatures.Tag, v uint32) {
	var b [4]byte
	binary.BigEndian.PutUint32(b[:], v)
	m.add(tag, b[:])
}

func (m *meta) end() []byte { return append(m.b.Bytes(), 0xff) }

func gcmSeal(k, nonce, plain, aad []byte) (ct, tag []byte) {
	g := must(cipher.NewGCM(must(aes.NewCipher(k))))
	out := g.Seal(nil, nonce, plain, aad)
	return out[:len(plain)], out[len(plain):]
}

func requestMeta(epoch []byte, expires, counter, flags uint32) []byte {
	var m meta
	m.add(signatures.Tag_TAG_SIGNATURE_TYPE, []byte{byte(signatures.SignatureType_SIGNATURE_TYPE_AES_GCM_PERSONALIZED)})
	m.add(signatures.Tag_TAG_DOMAIN, []byte{byte(universal.Domain_DOMAIN_VEHICLE_SECURITY)})
	m.add(signatures.Tag_TAG_PERSONALIZATION, []byte(vin))
	m.add(signatures.Tag_TAG_EPOCH, epoch)
	m.addU32(signatures.Tag_TAG_EXPIRES_AT, expires)
	m.addU32(signatures.Tag_TAG_COUNTER, counter)
	if flags > 0 {
		m.addU32(signatures.Tag_TAG_FLAGS, flags)
	}
	return m.end()
}

func main() {
	// --- Keys and shared key (spec) ---
	priv := must(ecdh.P256().NewPrivateKey(h(clientPriv)))
	shared := must(priv.ECDH(must(ecdh.P256().NewPublicKey(h(vehiclePub)))))
	digest := sha1.Sum(shared) //nolint:gosec // protocol-defined
	k := digest[:16]
	check("K", k, h(specK))
	infoKey := hmac.New(sha256.New, k)
	infoKey.Write([]byte("session info"))
	check("session info key", infoKey.Sum(nil), h(specInfoKey))

	// --- AES-GCM + metadata (spec HVAC example, domain 3, so build it explicitly) ---
	var sm meta
	sm.add(signatures.Tag_TAG_SIGNATURE_TYPE, []byte{5})
	sm.add(signatures.Tag_TAG_DOMAIN, []byte{3})
	sm.add(signatures.Tag_TAG_PERSONALIZATION, []byte(vin))
	sm.add(signatures.Tag_TAG_EPOCH, h(epochHex))
	sm.addU32(signatures.Tag_TAG_EXPIRES_AT, 2655)
	sm.addU32(signatures.Tag_TAG_COUNTER, 7)
	sm.addU32(signatures.Tag_TAG_FLAGS, 2)
	check("spec metadata", sm.end(), h(specMeta))
	aad := sha256.Sum256(h(specMeta))
	ct, tag := gcmSeal(k, h(specNonce), h(specPlain), aad[:])
	check("spec ciphertext", ct, h(specCT))
	check("spec tag", tag, h(specTag))

	// --- Our vectors (deterministic inputs) ---
	clientPub := priv.PublicKey().Bytes()
	routing := h("2c907bd76c640d360b3027dc7404efde")
	uuid := h("1588d5a30eabc6f8fc9a951b11f6fd11")
	nonce := h("000102030405060708090a0b")
	const counter, expires, flags = uint32(8), uint32(2665), uint32(2)

	sessionReq := &universal.RoutableMessage{
		ToDestination:   &universal.Destination{SubDestination: &universal.Destination_Domain{Domain: universal.Domain_DOMAIN_VEHICLE_SECURITY}},
		FromDestination: &universal.Destination{SubDestination: &universal.Destination_RoutingAddress{RoutingAddress: routing}},
		Payload: &universal.RoutableMessage_SessionInfoRequest{SessionInfoRequest: &universal.SessionInfoRequest{
			PublicKey: clientPub, Challenge: uuid,
		}},
		Uuid: uuid,
	}

	// RKE unlock (0) and lock (1).
	rke := func(action vcsec.RKEAction_E) (msgBytes, reqTag []byte) {
		plain := must(proto.Marshal(&vcsec.UnsignedMessage{SubMessage: &vcsec.UnsignedMessage_RKEAction{RKEAction: action}}))
		m := requestMeta(h(epochHex), expires, counter, flags)
		a := sha256.Sum256(m)
		c, t := gcmSeal(k, nonce, plain, a[:])
		msg := &universal.RoutableMessage{
			ToDestination:   &universal.Destination{SubDestination: &universal.Destination_Domain{Domain: universal.Domain_DOMAIN_VEHICLE_SECURITY}},
			FromDestination: &universal.Destination{SubDestination: &universal.Destination_RoutingAddress{RoutingAddress: routing}},
			Payload:         &universal.RoutableMessage_ProtobufMessageAsBytes{ProtobufMessageAsBytes: c},
			SubSigData: &universal.RoutableMessage_SignatureData{SignatureData: &signatures.SignatureData{
				SignerIdentity: &signatures.KeyIdentity{IdentityType: &signatures.KeyIdentity_PublicKey{PublicKey: clientPub}},
				SigType: &signatures.SignatureData_AES_GCM_PersonalizedData{AES_GCM_PersonalizedData: &signatures.AES_GCM_Personalized_Signature_Data{
					Epoch: h(epochHex), Nonce: nonce, Counter: counter, ExpiresAt: expires, Tag: t,
				}},
			}},
			Uuid:  uuid,
			Flags: flags,
		}
		return must(proto.Marshal(msg)), t
	}
	unlockMsg, unlockTag := rke(vcsec.RKEAction_E_RKE_ACTION_UNLOCK)
	lockMsg, _ := rke(vcsec.RKEAction_E_RKE_ACTION_LOCK)

	// Encrypted response to the unlock, as the car would send it.
	respPlain := must(proto.Marshal(&vcsec.FromVCSECMessage{SubMessage: &vcsec.FromVCSECMessage_CommandStatus{
		CommandStatus: &vcsec.CommandStatus{OperationStatus: vcsec.OperationStatus_E_OPERATIONSTATUS_OK},
	}}))
	// signedResponse builds a reply to the unlock, encrypted and signed as the
	// car would send it. status (may be nil) is the routing-level
	// signedMessageStatus; its fault is part of the signed metadata.
	signedResponse := func(plain []byte, counter uint32, status *universal.MessageStatus) *universal.RoutableMessage {
		var rm meta
		rm.add(signatures.Tag_TAG_SIGNATURE_TYPE, []byte{byte(signatures.SignatureType_SIGNATURE_TYPE_AES_GCM_RESPONSE)})
		rm.add(signatures.Tag_TAG_DOMAIN, []byte{byte(universal.Domain_DOMAIN_VEHICLE_SECURITY)})
		rm.add(signatures.Tag_TAG_PERSONALIZATION, []byte(vin))
		rm.addU32(signatures.Tag_TAG_COUNTER, counter)
		rm.addU32(signatures.Tag_TAG_FLAGS, flags)
		rm.add(signatures.Tag_TAG_REQUEST_HASH, append([]byte{byte(signatures.SignatureType_SIGNATURE_TYPE_AES_GCM_PERSONALIZED)}, unlockTag...))
		fault := status.GetSignedMessageFault()
		if fault < 0 {
			panic("negative fault")
		}
		rm.addU32(signatures.Tag_TAG_FAULT, uint32(fault)) //nolint:gosec // checked non-negative above
		ra := sha256.Sum256(rm.end())
		respNonce := h("0b0a09080706050403020100")
		rc, rt := gcmSeal(k, respNonce, plain, ra[:])
		return &universal.RoutableMessage{
			ToDestination:       &universal.Destination{SubDestination: &universal.Destination_RoutingAddress{RoutingAddress: routing}},
			FromDestination:     &universal.Destination{SubDestination: &universal.Destination_Domain{Domain: universal.Domain_DOMAIN_VEHICLE_SECURITY}},
			Payload:             &universal.RoutableMessage_ProtobufMessageAsBytes{ProtobufMessageAsBytes: rc},
			SignedMessageStatus: status,
			SubSigData: &universal.RoutableMessage_SignatureData{SignatureData: &signatures.SignatureData{
				SigType: &signatures.SignatureData_AES_GCM_ResponseData{AES_GCM_ResponseData: &signatures.AES_GCM_Response_Signature_Data{
					Nonce: respNonce, Counter: counter, Tag: rt,
				}},
			}},
			RequestUuid: uuid,
			Flags:       flags,
		}
	}
	resp := signedResponse(respPlain, 9, nil)
	// The final reply (no commandStatus): Tesla's executeRKEAction is done here.
	respFinal := signedResponse(must(proto.Marshal(&vcsec.FromVCSECMessage{})), 10, nil)
	// Authenticated, but the car can't do it (e.g. a door open): a failure.
	respNominal := signedResponse(must(proto.Marshal(&vcsec.FromVCSECMessage{SubMessage: &vcsec.FromVCSECMessage_NominalError{
		NominalError: &errors.NominalError{GenericError: errors.GenericError_E_GENERICERROR_CLOSURES_OPEN},
	}})), 11, nil)
	// Signed "busy" (routing status WAIT): try again shortly.
	respBusy := signedResponse([]byte{}, 12, &universal.MessageStatus{OperationStatus: universal.OperationStatus_E_OPERATIONSTATUS_WAIT})
	// Unsigned busy fault, as a waking car (or anyone nearby) may send.
	respBusyUnsigned := &universal.RoutableMessage{
		ToDestination:   &universal.Destination{SubDestination: &universal.Destination_RoutingAddress{RoutingAddress: routing}},
		FromDestination: &universal.Destination{SubDestination: &universal.Destination_Domain{Domain: universal.Domain_DOMAIN_VEHICLE_SECURITY}},
		SignedMessageStatus: &universal.MessageStatus{
			OperationStatus:    universal.OperationStatus_E_OPERATIONSTATUS_ERROR,
			SignedMessageFault: universal.MessageFault_E_MESSAGEFAULT_ERROR_BUSY,
		},
		RequestUuid: uuid,
	}

	// Add-key request (driver role), sent raw (not a RoutableMessage).
	addKey := must(proto.Marshal(&vcsec.ToVCSECMessage{SignedMessage: &vcsec.SignedMessage{
		ProtobufMessageAsBytes: must(proto.Marshal(&vcsec.UnsignedMessage{SubMessage: &vcsec.UnsignedMessage_WhitelistOperation{
			WhitelistOperation: &vcsec.WhitelistOperation{
				SubMessage: &vcsec.WhitelistOperation_AddKeyToWhitelistAndAddPermissions{
					AddKeyToWhitelistAndAddPermissions: &vcsec.PermissionChange{
						Key: &vcsec.PublicKey{PublicKeyRaw: clientPub}, KeyRole: keys.Role_ROLE_DRIVER,
					},
				},
				MetadataForKey: &vcsec.KeyMetadata{KeyFormFactor: vcsec.KeyFormFactor_KEY_FORM_FACTOR_UNKNOWN},
			},
		}})),
		SignatureType: vcsec.SignatureType_SIGNATURE_TYPE_PRESENT_KEY,
	}}))

	// Lock-state read (as tesla-control body-controller-state does it): an
	// UNSIGNED information request; the car answers in plain text, even asleep.
	statusReq := must(proto.Marshal(&universal.RoutableMessage{
		ToDestination:   &universal.Destination{SubDestination: &universal.Destination_Domain{Domain: universal.Domain_DOMAIN_VEHICLE_SECURITY}},
		FromDestination: &universal.Destination{SubDestination: &universal.Destination_RoutingAddress{RoutingAddress: routing}},
		Payload: &universal.RoutableMessage_ProtobufMessageAsBytes{ProtobufMessageAsBytes: must(proto.Marshal(&vcsec.UnsignedMessage{
			SubMessage: &vcsec.UnsignedMessage_InformationRequest{InformationRequest: &vcsec.InformationRequest{
				InformationRequestType: vcsec.InformationRequestType_INFORMATION_REQUEST_TYPE_GET_STATUS,
			}},
		}))},
		Uuid: uuid,
	}))
	statusReply := func(lock vcsec.VehicleLockState_E) []byte {
		return must(proto.Marshal(&universal.RoutableMessage{
			ToDestination:   &universal.Destination{SubDestination: &universal.Destination_RoutingAddress{RoutingAddress: routing}},
			FromDestination: &universal.Destination{SubDestination: &universal.Destination_Domain{Domain: universal.Domain_DOMAIN_VEHICLE_SECURITY}},
			Payload: &universal.RoutableMessage_ProtobufMessageAsBytes{ProtobufMessageAsBytes: must(proto.Marshal(&vcsec.FromVCSECMessage{
				SubMessage: &vcsec.FromVCSECMessage_VehicleStatus{VehicleStatus: &vcsec.VehicleStatus{
					VehicleLockState:   lock,
					VehicleSleepStatus: vcsec.VehicleSleepStatus_E_VEHICLE_SLEEP_STATUS_ASLEEP,
					ClosureStatuses:    &vcsec.ClosureStatuses{FrontDriverDoor: vcsec.ClosureState_E_CLOSURESTATE_CLOSED},
				}},
			}))},
		}))
	}

	// Car's handshake reply: SessionInfo from the spec, signed with the spec's challenge.
	encodedInfo := must(proto.Marshal(&signatures.SessionInfo{
		Counter: 6, PublicKey: h(vehiclePub), Epoch: h(epochHex), ClockTime: 2650,
	}))
	var im meta
	im.add(signatures.Tag_TAG_SIGNATURE_TYPE, []byte{byte(signatures.SignatureType_SIGNATURE_TYPE_HMAC)})
	im.add(signatures.Tag_TAG_PERSONALIZATION, []byte(vin))
	im.add(signatures.Tag_TAG_CHALLENGE, uuid)
	ih := hmac.New(sha256.New, h(specInfoKey))
	ih.Write(im.end())
	ih.Write(encodedInfo)
	infoTag := ih.Sum(nil)
	check("spec session info tag", infoTag, h("996c1fe38331be138f8039c194b14db2198846ed7d8251e6749284d7b32ea002"))
	sessionReply := must(proto.Marshal(&universal.RoutableMessage{
		ToDestination:   &universal.Destination{SubDestination: &universal.Destination_RoutingAddress{RoutingAddress: routing}},
		FromDestination: &universal.Destination{SubDestination: &universal.Destination_Domain{Domain: universal.Domain_DOMAIN_VEHICLE_SECURITY}},
		Payload:         &universal.RoutableMessage_SessionInfo{SessionInfo: encodedInfo},
		SubSigData: &universal.RoutableMessage_SignatureData{SignatureData: &signatures.SignatureData{
			SigType: &signatures.SignatureData_SessionInfoTag{SessionInfoTag: &signatures.HMAC_Signature_Data{Tag: infoTag}},
		}},
		RequestUuid: uuid,
	}))

	sum := sha1.Sum([]byte(vin)) //nolint:gosec // protocol-defined
	fmt.Println("// Generated by: go run ./cmd/blevectors  (self-checked against Tesla's protocol spec)")
	for _, kv := range [][2]string{
		{"CLIENT_PUB", hex.EncodeToString(clientPub)},
		{"SHARED_X", hex.EncodeToString(shared)},
		{"K", hex.EncodeToString(k)},
		{"LOCAL_NAME", fmt.Sprintf("S%02xC", sum[:8])},
		{"SESSION_REQ", hex.EncodeToString(must(proto.Marshal(sessionReq)))},
		{"SESSION_REPLY", hex.EncodeToString(sessionReply)},
		{"UNLOCK_META", hex.EncodeToString(requestMeta(h(epochHex), expires, counter, flags))},
		{"UNLOCK_MSG", hex.EncodeToString(unlockMsg)},
		{"LOCK_MSG", hex.EncodeToString(lockMsg)},
		{"RESPONSE", hex.EncodeToString(must(proto.Marshal(resp)))},
		{"RESPONSE_PLAIN", hex.EncodeToString(respPlain)},
		{"RESPONSE_FINAL", hex.EncodeToString(must(proto.Marshal(respFinal)))},
		{"RESPONSE_NOMINAL", hex.EncodeToString(must(proto.Marshal(respNominal)))},
		{"RESPONSE_BUSY", hex.EncodeToString(must(proto.Marshal(respBusy)))},
		{"RESPONSE_BUSY_UNSIGNED", hex.EncodeToString(must(proto.Marshal(respBusyUnsigned)))},
		{"ADD_KEY", hex.EncodeToString(addKey)},
		{"STATUS_REQ", hex.EncodeToString(statusReq)},
		{"STATUS_LOCKED", hex.EncodeToString(statusReply(vcsec.VehicleLockState_E_VEHICLELOCKSTATE_LOCKED))},
		{"STATUS_UNLOCKED", hex.EncodeToString(statusReply(vcsec.VehicleLockState_E_VEHICLELOCKSTATE_UNLOCKED))},
		{"STATUS_SELECTIVE", hex.EncodeToString(statusReply(vcsec.VehicleLockState_E_VEHICLELOCKSTATE_SELECTIVE_UNLOCKED))},
	} {
		fmt.Printf("%s=%s\n", kv[0], kv[1])
	}
}
