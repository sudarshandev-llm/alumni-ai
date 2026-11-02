import asyncio
import os
import sys

# Ensure project root is in sys.path
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

from app.services.voice_service import (
    process_voice_query,
    detect_query_language,
    format_for_speech_synthesis,
    STOP_WORDS,
    ACK_WORDS
)
from app.database import init_db, save_user
from app.services.ai_service import fallback_generate, clean_ai_response

async def run_tests():
    init_db()
    save_user("test_user_1", "Aarav", "aarav@example.com", "google", False)
    print("=" * 60)
    print("RUNNING MAY VOICE ASSISTANT COMPREHENSIVE VERIFICATION SUITE")
    print("=" * 60)
    passed = 0
    total = 0

    def assert_test(cond, title):
        nonlocal passed, total
        total += 1
        if cond:
            print(f"[PASS] {title}")
            passed += 1
        else:
            print(f"[FAIL] {title}")

    # Scenario 1: Authenticated user display name
    auth_user = {"id": "test_user_1", "username": "Aarav", "login_method": "google"}
    res_auth = await process_voice_query("Hello May", mode="professional", user=auth_user)
    assert_test(isinstance(res_auth.get("reply"), str) and len(res_auth["reply"]) > 0, "Scenario 1: Authenticated user query processed successfully")

    # Scenario 2: Guest user (no fabricated name)
    guest_user = {"id": "guest_123", "username": "Guest_9921", "login_method": "guest"}
    res_guest = await process_voice_query("Who am I?", mode="professional", user=guest_user)
    reply_lower = res_guest.get("reply", "").lower()
    assert_test("guest_9921" not in reply_lower and "sudarshan" not in reply_lower and "soham" not in reply_lower, "Scenario 2: Guest user not addressed with fabricated name or developer name")

    # Scenario 3: Developer names not injected into ordinary queries
    res_math = await process_voice_query("What is 15 squared?", mode="professional", user=auth_user)
    reply_math = res_math.get("reply", "").lower()
    assert_test("sudarshan" not in reply_math and "soham" not in reply_math, "Scenario 3: Developer names NOT injected into math/ordinary queries")

    # Scenario 4: Hindi and Hinglish language detection & formatting
    lang_hi = detect_query_language("May, ye kaise kaam karta hai?")
    lang_en = detect_query_language("What is the time complexity of quicksort?")
    lang_devanagari = detect_query_language("नमस्ते, आप कैसी हैं?")
    assert_test(lang_hi == "hi-IN" and lang_devanagari == "hi-IN" and lang_en == "en-IN", f"Scenario 4: Language detection correctly routes hi-IN and en-IN (got {lang_hi}, {lang_devanagari}, {lang_en})")

    # Scenario 5: Simple questions receive concise answers (15 squared -> 225.)
    fallback_math = fallback_generate("What is 15 squared?", mode="may")
    assert_test("225" in fallback_math and len(fallback_math.strip()) <= 10, f"Scenario 5: Simple math query receives concise answer: '{fallback_math}'")

    # Scenario 6: Detailed requests receive comprehensive breakdown
    fallback_detail = fallback_generate("Explain this in detail", mode="may")
    assert_test(len(fallback_detail) > 100 and "step" in fallback_detail.lower(), "Scenario 6: Detailed request receives thorough, non-truncated explanation")

    # Scenario 7: Text formatting for speech synthesis (no markdown fences, proper pauses)
    raw_md = "Here is the code:\n```python\nprint('Hello')\n```\nCheck **bold** and `code` and AI API!"
    formatted_speech = format_for_speech_synthesis(raw_md)
    assert_test("```" not in formatted_speech and "**" not in formatted_speech and "A.I." in formatted_speech and "A.P.I." in formatted_speech, f"Scenario 7: Clean formatting for speech synthesis without raw markdown ({formatted_speech})")

    # Scenario 8: Pure acknowledgment produces silence (Speak Less, Listen More)
    res_ack1 = await process_voice_query("okay", mode="professional", user=auth_user)
    res_ack2 = await process_voice_query("theek hai", mode="professional", user=auth_user)
    assert_test(res_ack1.get("should_speak") is False and res_ack2.get("should_speak") is False, "Scenario 8: Acknowledgments ('okay', 'theek hai') yield should_speak=False")

    # Scenario 9: Stop words trigger immediate stop action and silence
    res_stop1 = await process_voice_query("stop", mode="professional", user=auth_user)
    res_stop2 = await process_voice_query("bas", mode="professional", user=auth_user)
    assert_test(res_stop1.get("action") == "stop" and res_stop1.get("should_speak") is False and res_stop2.get("action") == "stop" and res_stop2.get("should_speak") is False, "Scenario 9: Stop and Bas trigger action='stop' and should_speak=False")

    # Scenario 10: UI voice actions (e.g. open settings)
    res_settings = await process_voice_query("open settings", mode="professional", user=auth_user)
    assert_test(res_settings.get("action") == "open_settings" and res_settings.get("should_speak") is True, f"Scenario 10: Voice command 'open settings' parsed with action='{res_settings.get('action')}'")

    # Scenario 11: Developer identity returned ONLY when explicitly asked
    res_identity = fallback_generate("Who created Alumni AI?", mode="may")
    assert_test("Sudarshan" in res_identity and "Soham" in res_identity and "Team Alum" in res_identity, "Scenario 11: Team Alum creators accurately identified when explicitly asked")

    # Scenario 12: TTS resilience (graceful fallback if audio synthesis returns None)
    res_offline = await process_voice_query("Hello May", speaker="unknown_speaker", language="en-IN")
    assert_test(res_offline.get("reply") is not None and res_offline.get("provider") in ["sarvam_bulbul_neural", "webspeech_fallback"], "Scenario 12: Application never crashes on TTS failure; provides graceful audio fallback")

    # Scenario 13: STT Quality Guard (rejection outside en/hi/mr, low logprob, high no_speech_prob, or repetition)
    res_stt_rej = await process_voice_query(
        "foreign language query",
        mode="professional",
        stt_metadata={"language": "es", "avg_logprob": -0.2, "no_speech_prob": 0.05}
    )
    res_stt_logprob = await process_voice_query(
        "muffled voice",
        mode="professional",
        stt_metadata={"language": "en", "avg_logprob": -1.45, "no_speech_prob": 0.1}
    )
    res_stt_rep = await process_voice_query(
        "hello hello hello hello hello",
        mode="professional",
        stt_metadata={"language": "en", "avg_logprob": -0.1, "no_speech_prob": 0.01}
    )
    assert_test(
        res_stt_rej.get("reply") == "samjha nahi, phir se bolo" and
        res_stt_logprob.get("reply") == "samjha nahi, phir se bolo" and
        res_stt_rep.get("reply") == "samjha nahi, phir se bolo" and
        res_stt_rej.get("provider") == "stt_rejected",
        "Scenario 13: STT Quality Guard rejects invalid transcripts with 'samjha nahi, phir se bolo' without brain/tool call"
    )

    # Scenario 14: Fuzzy contact-name matching
    from app.services.voice_service import apply_fuzzy_contact_matching
    matched_text = apply_fuzzy_contact_matching("send message to kaustub on watsapp about alumi")
    assert_test(
        "Kaustubh" in matched_text and "WhatsApp" in matched_text and "Alumni" in matched_text,
        f"Scenario 14: Fuzzy contact matching correctly standardizes names ({matched_text})"
    )

    # Scenario 15: Voice Memory Save for authenticated user
    from app.database import get_user_memories, clear_user_memories
    clear_user_memories("test_user_1")
    await process_voice_query(
        "May, remember that my project is Neural Engine",
        mode="professional",
        user=auth_user,
        stt_metadata={"avg_logprob": -0.15, "no_speech_prob": 0.05}
    )
    user_mems = get_user_memories("test_user_1")
    mem_contents = [m["content"] for m in user_mems]
    assert_test(
        any("my project is Neural Engine" in c or "Neural Engine" in c for c in mem_contents),
        f"Scenario 15: Voice query saves facts into user_memories for authenticated users ({mem_contents})"
    )

    # Scenario 16: Voice Memory Skip for guest users
    clear_user_memories("guest_123")
    await process_voice_query(
        "Remember that I live in Pune",
        mode="professional",
        user=guest_user,
        stt_metadata={"avg_logprob": -0.1, "no_speech_prob": 0.05}
    )
    guest_mems = get_user_memories("guest_123")
    assert_test(
        len(guest_mems) == 0,
        f"Scenario 16: Guest user memories are skipped and never stored ({guest_mems})"
    )

    # Scenario 17: Voice Memory Skip for low-confidence transcripts
    clear_user_memories("test_user_1")
    await process_voice_query(
        "Remember that I like quantum computing",
        mode="professional",
        user=auth_user,
        stt_metadata={"avg_logprob": -0.85, "no_speech_prob": 0.05}
    )
    low_conf_mems = get_user_memories("test_user_1")
    assert_test(
        len(low_conf_mems) == 0,
        f"Scenario 17: Low-confidence transcript skips memory save (logprob=-0.85 < -0.7)"
    )

    print("=" * 60)
    print(f"VERIFICATION COMPLETE: {passed}/{total} TESTS PASSED ({int(passed/total*100)}%)")
    print("=" * 60)

if __name__ == "__main__":
    asyncio.run(run_tests())
