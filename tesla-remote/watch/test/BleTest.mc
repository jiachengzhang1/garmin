import Toybox.Application;
import Toybox.Cryptography;
import Toybox.Lang;
import Toybox.Test;
import Toybox.Time;

// Bluetooth key tests. Expected values come from `go run ./cmd/blevectors`
// (server/), which checks itself against the worked example in Tesla's
// protocol spec before printing. Regenerate this file if the protocol changes.
(:test)
module BleVectors {
    const VIN = "5YJ30123456789ABC";
    const CLIENT_PRIV_BE = "2538cdc29a97c19c1e99a637d6cf4f8c970c118b56ede1e6323e6d162c4b30db";
    const VEHICLE_PUB = "04c7a1f47138486aa4729971494878d33b1a24e39571f748a6e16c5955b3d877d3a6aaa0e955166474af5d32c410f439a2234137ad1bb085fd4e8813c958f11d97";
    const ROUTING = "2c907bd76c640d360b3027dc7404efde";
    const UUID = "1588d5a30eabc6f8fc9a951b11f6fd11";
    const NONCE = "000102030405060708090a0b";
    const CLIENT_PUB = "04b2b6bc68c2da0665ce656815594996c62394edd8bea905fe781a754fe6a845a714330902f225e9269d466e05b349981fda9d85cc23c6fb444aa73b629105dc6e";
    const SHARED_X = "6b9a2844b300e6a85e4474f70b31b23de2d8f7d3e594784cdfe8318031442f8b";
    const K = "1b2fce19967b79db696f909cff89ea9a";
    const LOCAL_NAME = "Sade9a822faa374f8C";
    const SESSION_REQ = "320208023a1212102c907bd76c640d360b3027dc7404efde9a03101588d5a30eabc6f8fc9a951b11f6fd1172550a4104b2b6bc68c2da0665ce656815594996c62394edd8bea905fe781a754fe6a845a714330902f225e9269d466e05b349981fda9d85cc23c6fb444aa73b629105dc6e12101588d5a30eabc6f8fc9a951b11f6fd11";
    const SESSION_REPLY = "321212102c907bd76c640d360b3027dc7404efde3a0208029203101588d5a30eabc6f8fc9a951b11f6fd117a5c0806124104c7a1f47138486aa4729971494878d33b1a24e39571f748a6e16c5955b3d877d3a6aaa0e955166474af5d32c410f439a2234137ad1bb085fd4e8813c958f11d971a104c463f9cc0d3d26906e982ed224adde6255a0a00006a2432220a20996c1fe38331be138f8039c194b14db2198846ed7d8251e6749284d7b32ea002";
    const UNLOCK_MSG = "320208023a1212102c907bd76c640d360b3027dc7404efde9a03101588d5a30eabc6f8fc9a951b11f6fd11a003025202095c6a80010a430a4104b2b6bc68c2da0665ce656815594996c62394edd8bea905fe781a754fe6a845a714330902f225e9269d466e05b349981fda9d85cc23c6fb444aa73b629105dc6e2a390a104c463f9cc0d3d26906e982ed224adde6120c000102030405060708090a0b180825690a00002a1001cd46f5d4b7f5dddda8723c91851321";
    const LOCK_MSG = "320208023a1212102c907bd76c640d360b3027dc7404efde9a03101588d5a30eabc6f8fc9a951b11f6fd11a003025202095d6a80010a430a4104b2b6bc68c2da0665ce656815594996c62394edd8bea905fe781a754fe6a845a714330902f225e9269d466e05b349981fda9d85cc23c6fb444aa73b629105dc6e2a390a104c463f9cc0d3d26906e982ed224adde6120c000102030405060708090a0b180825690a00002a10e37fde325106341756b4efe9845b7cc4";
    const RESPONSE = "321212102c907bd76c640d360b3027dc7404efde3a0208029203101588d5a30eabc6f8fc9a951b11f6fd11a003025202a2866a244a220a0c0b0a0908070605040302010010091a1078c55f4fca6b4f9544eddabe9774e509";
    const ADD_KEY = "0a52124e82014b32002a470a430a4104b2b6bc68c2da0665ce656815594996c62394edd8bea905fe781a754fe6a845a714330902f225e9269d466e05b349981fda9d85cc23c6fb444aa73b629105dc6e20031802"; // gitleaks:allow (public test vector)
    const RESPONSE_FINAL = "321212102c907bd76c640d360b3027dc7404efde3a0208029203101588d5a30eabc6f8fc9a951b11f6fd11a0030252006a244a220a0c0b0a09080706050403020100100a1a102dd78e1c386a7761205d07b3f5b21f2a";
    const RESPONSE_NOMINAL = "321212102c907bd76c640d360b3027dc7404efde3a0208029203101588d5a30eabc6f8fc9a951b11f6fd11a0030252057284aa95676a244a220a0c0b0a09080706050403020100100b1a106b73001756965ef9d375aabce1f0783a";
    const RESPONSE_BUSY = "321212102c907bd76c640d360b3027dc7404efde3a020802620208019203101588d5a30eabc6f8fc9a951b11f6fd11a0030252006a244a220a0c0b0a09080706050403020100100c1a102669aed43e4e68435b7736cc88529ef8";
    const RESPONSE_BUSY_UNSIGNED = "321212102c907bd76c640d360b3027dc7404efde3a0208026204080210019203101588d5a30eabc6f8fc9a951b11f6fd11";
    const STATUS_REQ = "320208023a1212102c907bd76c640d360b3027dc7404efde9a03101588d5a30eabc6f8fc9a951b11f6fd1152020a00";
    const STATUS_LOCKED = "321212102c907bd76c640d360b3027dc7404efde3a02080252080a060a0010011802";
    const STATUS_UNLOCKED = "321212102c907bd76c640d360b3027dc7404efde3a02080252060a040a001802";
    const STATUS_SELECTIVE = "321212102c907bd76c640d360b3027dc7404efde3a02080252080a060a0010031802";

    function clientKey() as Cryptography.KeyPair {
        return TeslaKey.fromPrivateLE(Bytes.reverse(Bytes.fromHex(CLIENT_PRIV_BE)));
    }

    function sessionAfterHandshake() as TeslaSession {
        var s = new TeslaSession(VIN);
        var err = s.acceptSessionInfo(Bytes.fromHex(SESSION_REPLY), clientKey(), Bytes.fromHex(UUID));
        Test.assertMessage(err == null, "handshake should be accepted, got " + err);
        return s;
    }
}

(:test)
function bleAesBlockMatchesFips197(logger as Logger) as Boolean {
    var gcm = new AesGcm(Bytes.fromHex("000102030405060708090a0b0c0d0e0f"));
    Test.assertEqual(Bytes.toHex(gcm.block(Bytes.fromHex("00112233445566778899aabbccddeeff"))), "69c4e0d86a7b0430d8cdb78070b4c55a");
    return true;
}

(:test)
function bleGcmMatchesNistCase2(logger as Logger) as Boolean {
    var gcm = new AesGcm(new [16]b);
    var r = gcm.seal(new [12]b, new [16]b, []b);
    Test.assertEqual(Bytes.toHex(r[0]), "0388dace60b6a392f328c2b971b2fe78");
    Test.assertEqual(Bytes.toHex(r[1]), "ab6e47d42cec13bdf53a67b21257bddf");
    return true;
}

(:test)
function bleGcmMatchesTeslaSpecExample(logger as Logger) as Boolean {
    var meta = Bytes.fromHex("000105010103021135594a333031323334353637383941424303104c463f9cc0d3d26906e982ed224adde6040400000a5f050400000007070400000002ff");
    var gcm = new AesGcm(Bytes.fromHex(BleVectors.K));
    var r = gcm.seal(Bytes.fromHex("dbf79447fa156674dae1caed"), Bytes.fromHex("120452020801"), TeslaProto.sha256(meta));
    Test.assertEqual(Bytes.toHex(r[0]), "38038e8c0f2e");
    Test.assertEqual(Bytes.toHex(r[1]), "c228e0ff64991481db3a7bbc133696c5");
    // And it opens again; a flipped bit is rejected.
    var opened = gcm.open(Bytes.fromHex("dbf79447fa156674dae1caed"), r[0], TeslaProto.sha256(meta), r[1]);
    Test.assertEqual(Bytes.toHex(opened as ByteArray), "120452020801");
    var bad = r[1].slice(0, null);
    bad[0] = bad[0] ^ 1;
    Test.assert(gcm.open(Bytes.fromHex("dbf79447fa156674dae1caed"), r[0], TeslaProto.sha256(meta), bad) == null);
    return true;
}

(:test)
function bleKeyBytesConvertCorrectly(logger as Logger) as Boolean {
    var kp = BleVectors.clientKey();
    Test.assertEqual(Bytes.toHex(TeslaKey.publicRaw(kp)), BleVectors.CLIENT_PUB);
    Test.assertEqual(Bytes.toHex(TeslaKey.sharedX(kp, Bytes.fromHex(BleVectors.VEHICLE_PUB))), BleVectors.SHARED_X);
    Test.assertEqual(Bytes.toHex(TeslaKey.sessionKey(kp, Bytes.fromHex(BleVectors.VEHICLE_PUB)) as ByteArray), BleVectors.K);
    return true;
}

(:test)
function bleLocalNameFromVin(logger as Logger) as Boolean {
    Test.assertEqual(TeslaProto.localName(BleVectors.VIN), BleVectors.LOCAL_NAME);
    return true;
}

(:test)
function bleSessionRequestBytes(logger as Logger) as Boolean {
    var kp = BleVectors.clientKey();
    var b = TeslaProto.sessionRequest(TeslaKey.publicRaw(kp), Bytes.fromHex(BleVectors.ROUTING), Bytes.fromHex(BleVectors.UUID));
    Test.assertEqual(Bytes.toHex(b), BleVectors.SESSION_REQ);
    return true;
}

(:test)
function bleHandshakeVerifiesCarSignature(logger as Logger) as Boolean {
    var s = BleVectors.sessionAfterHandshake();
    Test.assertEqual(s.counter, 6);
    Test.assertEqual(Bytes.toHex(s.key), BleVectors.K);
    // A tampered reply (one bit flipped near the end = in the tag) must be refused.
    var bad = Bytes.fromHex(BleVectors.SESSION_REPLY);
    bad[bad.size() - 1] = bad[bad.size() - 1] ^ 1;
    var s2 = new TeslaSession(BleVectors.VIN);
    Test.assert("bad_signature".equals(s2.acceptSessionInfo(bad, BleVectors.clientKey(), Bytes.fromHex(BleVectors.UUID))));
    // Wrong VIN (personalization) must be refused too.
    var s3 = new TeslaSession("5YJ3E1EA0PF000000");
    Test.assert("bad_signature".equals(s3.acceptSessionInfo(Bytes.fromHex(BleVectors.SESSION_REPLY), BleVectors.clientKey(), Bytes.fromHex(BleVectors.UUID))));
    return true;
}

(:test)
function bleUnlockAndLockMessageBytes(logger as Logger) as Boolean {
    var kp = BleVectors.clientKey();
    var pub = TeslaKey.publicRaw(kp);
    var s = BleVectors.sessionAfterHandshake();
    s.counter = 7; // vectors use counter 8 (the command increments first)
    var unlock = s.command(TeslaProto.rkePlain(TeslaProto.RKE_UNLOCK), pub, Bytes.fromHex(BleVectors.ROUTING),
        Bytes.fromHex(BleVectors.UUID), Bytes.fromHex(BleVectors.NONCE), 2665);
    Test.assertEqual(Bytes.toHex(unlock), BleVectors.UNLOCK_MSG);
    // The car's replies, as Tesla's library reads them:
    // signed commandStatus OK = accepted (not done yet: the final reply follows)...
    var replyErr = s.checkReply(Bytes.fromHex(BleVectors.RESPONSE));
    Test.assertMessage("accepted".equals(replyErr), "commandStatus OK should be 'accepted', got " + replyErr);
    // ...the final signed reply (no commandStatus) = done...
    replyErr = s.checkReply(Bytes.fromHex(BleVectors.RESPONSE_FINAL));
    Test.assertMessage(replyErr == null, "final reply should be done, got " + replyErr);
    // ...a signed refusal (door open) is a failure, never "Done"...
    replyErr = s.checkReply(Bytes.fromHex(BleVectors.RESPONSE_NOMINAL));
    Test.assertMessage("nominal2".equals(replyErr), "nominal error, got " + replyErr);
    // ...busy (signed or not) means: send a fresh command.
    Test.assert("busy".equals(s.checkReply(Bytes.fromHex(BleVectors.RESPONSE_BUSY))));
    Test.assert("busy".equals(s.checkReply(Bytes.fromHex(BleVectors.RESPONSE_BUSY_UNSIGNED))));
    // A tampered final reply is not done.
    var badFinal = Bytes.fromHex(BleVectors.RESPONSE_FINAL);
    badFinal[badFinal.size() - 1] = badFinal[badFinal.size() - 1] ^ 1;
    Test.assert("bad_signature".equals(s.checkReply(badFinal)));
    // ...and a tampered one is not.
    var bad = Bytes.fromHex(BleVectors.RESPONSE);
    bad[bad.size() - 1] = bad[bad.size() - 1] ^ 1;
    Test.assert(s.checkReply(bad) != null);
    var s2 = BleVectors.sessionAfterHandshake();
    s2.counter = 7;
    var lock = s2.command(TeslaProto.rkePlain(TeslaProto.RKE_LOCK), pub, Bytes.fromHex(BleVectors.ROUTING),
        Bytes.fromHex(BleVectors.UUID), Bytes.fromHex(BleVectors.NONCE), 2665);
    Test.assertEqual(Bytes.toHex(lock), BleVectors.LOCK_MSG);
    return true;
}

(:test)
function bleAddKeyRequestBytes(logger as Logger) as Boolean {
    Test.assertEqual(Bytes.toHex(TeslaProto.addKeyRequest(TeslaKey.publicRaw(BleVectors.clientKey()))), BleVectors.ADD_KEY);
    return true;
}

(:test)
function blePbVarintRoundTrip(logger as Logger) as Boolean {
    var vals = [0, 1, 127, 128, 300, 65535, 2147483647];
    for (var i = 0; i < vals.size(); i++) {
        var w = new PbWriter().uint32(3, vals[i]);
        var d = Pb.parse(w.buf);
        Test.assertEqual(Pb.getNumber(d, 3), vals[i]);
    }
    return true;
}

(:test)
function bleFramerSplitsAndRejoins(logger as Logger) as Boolean {
    // 45-byte message → 2-byte length + 45 bytes = 47 → chunks of 20, 20, 7.
    var msg = []b;
    for (var i = 0; i < 45; i++) {
        msg.add(i);
    }
    var chunks = Framer.split(msg, 20);
    Test.assertEqual(chunks.size(), 3);
    Test.assertEqual(Bytes.toHex(chunks[0].slice(0, 2)), "002d");
    Test.assertEqual(chunks[2].size(), 7);

    // Rejoin, arriving in odd pieces, with a second message glued to the end.
    var f = new Framer();
    var got = [] as Array<ByteArray>;
    got.addAll(f.push(chunks[0]));
    got.addAll(f.push(chunks[1]));
    Test.assertEqual(got.size(), 0); // not complete yet
    Test.assertEqual(f.pending(), 40); // part of a reply is here: BleKey keeps waiting
    var tail = chunks[2].slice(0, null);
    tail.addAll([0x00, 0x02, 0xAA, 0xBB]b);
    got.addAll(f.push(tail));
    Test.assertEqual(got.size(), 2);
    Test.assertEqual(Bytes.toHex(got[0]), Bytes.toHex(msg));
    Test.assertEqual(Bytes.toHex(got[1]), "aabb");
    Test.assertEqual(f.pending(), 0); // between messages

    // A length over Tesla's 1024-byte limit is garbage: dropped, not buffered.
    Test.assertEqual(f.push([0xFF, 0xFF, 0x01]b).size(), 0);
    Test.assertEqual(f.push([0x00, 0x01, 0x07]b).size(), 1); // and the next message still works
    return true;
}

(:test)
function bleErrorsAreFriendly(logger as Logger) as Boolean {
    Test.assert(BleUi.error("not_found").find("(") == null);  // plain message, no code
    Test.assert(BleUi.error("not_paired").find("(") == null);
    Test.assert(BleUi.error("timeout").find("(timeout)") != null); // link problems show the code
    Test.assert(BleUi.error("fault17").find("(fault17)") != null);
    Test.assert(BleUi.error("bad_signature").equals(BleUi.error("decode")));
    return true;
}

(:test)
function bleStatusRequestAndLockState(logger as Logger) as Boolean {
    // Request bytes match Tesla's library (unsigned GET_STATUS).
    Test.assertEqual(Bytes.toHex(TeslaProto.statusRequest(Bytes.fromHex(BleVectors.ROUTING), Bytes.fromHex(BleVectors.UUID))),
        BleVectors.STATUS_REQ);
    Test.assert(TeslaProto.lockState(Bytes.fromHex(BleVectors.STATUS_LOCKED)) == true);
    Test.assert(TeslaProto.lockState(Bytes.fromHex(BleVectors.STATUS_UNLOCKED)) == false);
    Test.assert(TeslaProto.lockState(Bytes.fromHex(BleVectors.STATUS_SELECTIVE)) == false); // some doors open = unlocked
    // A command reply is not a status reply.
    Test.assert(TeslaProto.lockState(Bytes.fromHex(BleVectors.SESSION_REPLY)) == null);
    return true;
}

(:test)
function bleLogKeepsLast20(logger as Logger) as Boolean {
    var before = Application.Storage.getValue(BleLog.KEY); // put back afterwards
    Application.Storage.deleteValue(BleLog.KEY);
    Test.assert(BleLog.nextPayload() == null);
    for (var i = 0; i < 25; i++) {
        BleLog.add(i % 2 == 0 ? :unlock : :lock, "ok");
    }
    Test.assertEqual(BleLog.entries().size(), 20);
    var p = BleLog.nextPayload() as String;
    Test.assert(p.find("ev=lock&at=") == 0); // oldest kept is #5 (odd → lock)
    BleLog.dropFirst();
    Test.assertEqual(BleLog.entries().size(), 19);
    if (before != null) {
        Application.Storage.setValue(BleLog.KEY, before as Application.Storage.ValueType);
    } else {
        Application.Storage.deleteValue(BleLog.KEY);
    }
    return true;
}

(:test)
function bleLogMarksTheRightEntry(logger as Logger) as Boolean {
    Application.Storage.deleteValue(BleLog.KEY);
    var old = BleLog.add(:unlock, "sent");          // an earlier unconfirmed unlock
    var mine = old + 1;
    BleLog.entries();
    var list = BleLog.entries();
    list.add([mine, "lock", "sent"]);              // this action, a second later
    Application.Storage.setValue(BleLog.KEY, list as Array<Application.Storage.ValueType>);
    BleLog.markOk(mine, :lock);
    var e = BleLog.entries();
    Test.assert("sent".equals((e[0] as Array)[2] as String));          // the earlier unlock stays unconfirmed
    Test.assert("ok".equals((e[1] as Array)[2] as String));
    // Already reported and dropped: the confirmation becomes its own entry.
    BleLog.dropFirst();
    BleLog.dropFirst();
    BleLog.markOk(mine, :lock);
    Test.assertEqual(BleLog.entries().size(), 1);
    Test.assert((BleLog.nextPayload() as String).find("&st=ok") != null);
    Application.Storage.deleteValue(BleLog.KEY);
    return true;
}

// Finding the car: its name when the watch can read it, else Tesla's iBeacon.
(:test)
function bleAdvertisementFindsTheCar(logger as Logger) as Boolean {
    var ours = BleVectors.LOCAL_NAME;
    var flags = "020106";
    var beacon = "1aff4c000215" + "74278bdab64445208f0c720eaf059935" + "12345678c5"; // Tesla UUID, major/minor, tx
    var other = "1aff4c000215" + "00112233445566778899aabbccddeeff" + "12345678c5"; // someone else's iBeacon
    var nameAd = "1309" + Bytes.toHex(Bytes.ascii(ours));
    var otherName = "1309" + Bytes.toHex(Bytes.ascii("S0000000000000000C"));

    // Name in the raw data even when the system didn't parse it.
    Test.assert(ours.equals(TeslaAdv.nameIn(Bytes.fromHex(flags + nameAd))));
    Test.assertEqual(TeslaAdv.classify(null, Bytes.fromHex(flags + nameAd), ours), TeslaAdv.OURS);
    Test.assertEqual(TeslaAdv.classify(ours, null, ours), TeslaAdv.OURS);
    // Beacon only (name in the scan response the watch never sees): a candidate.
    Test.assertEqual(TeslaAdv.classify(null, Bytes.fromHex(flags + beacon), ours), TeslaAdv.BEACON);
    // Another Tesla that names itself, or a non-Tesla beacon: never ours.
    Test.assertEqual(TeslaAdv.classify(null, Bytes.fromHex(flags + beacon + otherName), ours), TeslaAdv.NONE);
    Test.assertEqual(TeslaAdv.classify("Phone", Bytes.fromHex(flags + beacon), ours), TeslaAdv.NONE);
    Test.assertEqual(TeslaAdv.classify(null, Bytes.fromHex(flags + other), ours), TeslaAdv.NONE);
    // A real Tesla's two packets (captured in the TEMPA research, MCH2022):
    // the advertisement the watch hears is a beacon; the name is only in the scan response.
    var advert = Bytes.fromHex("0201061aff4c00021574278bdab64445208f0c720eaf05993500001337c5");
    var scanResponse = Bytes.fromHex("030222111309533066373838356332616631613665663943");
    Test.assertEqual(TeslaAdv.classify(null, advert, ours), TeslaAdv.BEACON);
    Test.assert("S0f7885c2af1a6ef9C".equals(TeslaAdv.nameIn(scanResponse)));
    Test.assertEqual(TeslaAdv.classify(null, scanResponse, "S0f7885c2af1a6ef9C"), TeslaAdv.OURS);
    // Broken or cut-off data: no crash, no match.
    Test.assertEqual(TeslaAdv.classify(null, Bytes.fromHex("1aff4c0002157427"), ours), TeslaAdv.NONE);
    Test.assertEqual(TeslaAdv.classify(null, Bytes.fromHex("00"), ours), TeslaAdv.NONE);
    Test.assertEqual(TeslaAdv.classify(null, []b, ours), TeslaAdv.NONE);
    Test.assert(TeslaAdv.nameIn(Bytes.fromHex("0509ff000102")) == null);
    return true;
}

// The debug log keeps the last lines, survives in storage, and summarises
// car messages by field numbers only (no contents).
(:test)
function bleDebugLogKeepsStepsNotSecrets(logger as Logger) as Boolean {
    BleDebug.clear();
    BleDebug.mark(BleDebug.sym(:unlock));
    for (var i = 0; i < BleDebug.MAX + 5; i++) {
        BleDebug.add("step " + i.toString());
    }
    var l = BleDebug.lines();
    Test.assertEqual(l.size(), BleDebug.MAX);
    Test.assert(l[l.size() - 1].find("step " + (BleDebug.MAX + 4).toString()) != null);
    BleDebug._lines = null; // reload from storage
    Test.assertEqual(BleDebug.lines().size(), BleDebug.MAX);
    Test.assertEqual(BleDebug.sym(:handshake), "handshake");

    var s = BleDebug.reply(Bytes.fromHex(BleVectors.SESSION_REPLY));
    Test.assert(s.find("[6, 7, 13, 15, 50]") != null || s.find("[6,7,13,15,50]") != null);
    Test.assert(s.find("sig") != null);
    // Field numbers and sizes only: none of the car's key bytes.
    Test.assert(s.find("c7a1f471") == null);
    Test.assertEqual(BleDebug.reply(Bytes.fromHex("ff")), "1B undecodable");
    BleDebug.clear();
    Application.Storage.deleteValue(BleDebug.KEY);
    BleDebug._lines = null;
    return true;
}

// Hostile or broken input must fail cleanly, never crash the app
// (Monkey C array errors can't be caught).
(:test)
function bleParsersSurviveHostileInput(logger as Logger) as Boolean {
    // Length 0x7FFFFFFF at offset 3: i + len would overflow 32 bits.
    Test.assert(Pb.parse(Bytes.fromHex("080012ffffffff0700")) == null);
    // Truncated fixed64.
    Test.assert(Pb.parse(Bytes.fromHex("090102")) == null);
    // Wrong nonce / tag sizes are refused, not read past.
    var gcm = new AesGcm(new [16]b);
    Test.assert(gcm.open([1, 2, 3, 4]b, []b, []b, new [16]b) == null);
    Test.assert(gcm.open(new [12]b, []b, []b, [1, 2]b) == null);
    // A "car key" that isn't a point on the curve: no session key, no crash.
    var bogus = [0x04]b;
    bogus.addAll(new [64]b);
    Test.assert(TeslaKey.sessionKey(BleVectors.clientKey(), bogus) == null);
    return true;
}

// An old Bluetooth report must still reach the server (it only takes the
// last 14 days), so its time is clamped instead of the report being refused.
(:test)
function bleLogOldReportStillSent(logger as Logger) as Boolean {
    Application.Storage.deleteValue(BleLog.KEY);
    var list = [[Time.now().value() - 30 * 24 * 3600, "unlock", "sent"]] as Array<Application.Storage.ValueType>;
    Application.Storage.setValue(BleLog.KEY, list);
    var p = BleLog.nextPayload() as String;
    var from = (p.find("&at=") as Number) + 4;
    var to = p.find("&st=") as Number;
    var at = (p.substring(from, to) as String).toNumber() as Number;
    Test.assert(Time.now().value() - at <= 13 * 24 * 3600 + 5);
    Test.assert(p.find("ev=unlock") == 0 && p.find("&st=sent") != null);
    Application.Storage.deleteValue(BleLog.KEY);
    return true;
}

// Review fixes (0.7.5). The car's clock is anchored at a reply's FIRST chunk,
// so the framer must time each message correctly, even when one chunk ends a
// message and starts the next; only replies to us keep the watch waiting; and
// the anchor can't be moved back more than 10 s (a relay could fake an early
// first chunk: a held command then stays valid at most 15 + 10 s).
(:test)
function bleSlowLinkTimingAndCap(logger as Logger) as Boolean {
    var f = new Framer();
    // msg1 = 3 bytes, arrives as 2 + 3; msg2 = 1 byte; msg3 = 2 bytes split.
    Test.assertEqual(f.pushAt([0x00, 0x03, 0xA1]b, 100).size(), 0);
    var got = f.pushAt([0xA2, 0xA3, 0x00, 0x01, 0xB1, 0x00, 0x02, 0xC1]b, 200);
    Test.assertEqual(got.size(), 2);
    Test.assertEqual(f.starts()[0], 100); // msg1 began in the first chunk
    Test.assertEqual(f.starts()[1], 200); // msg2 began in the second, not at 100
    got = f.pushAt([0xC2]b, 300);
    Test.assertEqual(got.size(), 1);
    Test.assertEqual(f.starts()[0], 200); // msg3 began in the second chunk

    var reply = new Framer();
    reply.push([0x00, 0xAF, 0x32, 0x12]b); // start of a 175-byte reply to us
    Test.assert(reply.replyInProgress());
    var chatter = new Framer();
    chatter.push([0x00, 0x1F, 0x1A, 0x1D]b); // the car's 31-byte chatter
    Test.assert(!chatter.replyInProgress());
    Test.assert(!(new Framer()).replyInProgress());

    Test.assertEqual(TeslaProto.clockShift(-500), 0);
    Test.assertEqual(TeslaProto.clockShift(8500), 8500);
    Test.assertEqual(TeslaProto.clockShift(35000), 10000); // a faked early start is capped
    return true;
}
