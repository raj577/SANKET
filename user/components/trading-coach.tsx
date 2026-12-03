"use client";

import { useEffect, useRef, useState } from "react";
import type { FormEvent, KeyboardEvent } from "react";

import { ApiError, api } from "@/lib/api";
import styles from "./trading-coach.module.css";

type Exchange = { question: string; reply: string };

const STARTERS = [
  {
    label: "Protective put vs. collar",
    question: "Compare a protective put and a collar. What does each hedge cover, and what are the trade-offs?"
  },
  {
    label: "Hedge an index position",
    question: "How do puts and futures differ as hedges for a hypothetical index position?"
  },
  {
    label: "Review my trading routine",
    question: "How can I use a paper-trading journal to judge my decisions and expectancy after costs?"
  }
];

export function TradingCoach() {
  const [history, setHistory] = useState<Exchange[]>([]);
  const [draft, setDraft] = useState("");
  const [pending, setPending] = useState("");
  const [error, setError] = useState("");
  const [sending, setSending] = useState(false);
  const conversation = useRef<HTMLDivElement>(null);
  const composer = useRef<HTMLTextAreaElement>(null);
  const requestInFlight = useRef(false);

  useEffect(() => {
    const log = conversation.current;
    if (log) log.scrollTop = log.scrollHeight;
    if ((pending || history.length) && window.matchMedia("(max-width: 760px)").matches) {
      composer.current?.scrollIntoView({ block: "nearest" });
    }
  }, [history, pending, sending, error]);

  async function send(raw: string) {
    const question = raw.trim();
    if (!question || requestInFlight.current) return;
    requestInFlight.current = true;
    setDraft("");
    setPending(question);
    setError("");
    setSending(true);
    try {
      const response = await api.post<{ reply: string }>("/coach/chat", {
        question,
        history: history.slice(-4)
      });
      if (typeof response.reply !== "string" || !response.reply.trim()) {
        throw new Error("Empty Coach reply");
      }
      setHistory((current) => [...current, { question, reply: response.reply }]);
      setPending("");
    } catch (err) {
      setError(err instanceof ApiError && err.status === 404
        ? "Trading Coach is unavailable on this server."
        : err instanceof ApiError
          ? err.message
          : "The reply could not be loaded. Try again.");
    } finally {
      requestInFlight.current = false;
      setSending(false);
    }
  }

  function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    void send(draft);
  }

  function onComposerKey(event: KeyboardEvent<HTMLTextAreaElement>) {
    if (event.key === "Enter" && !event.shiftKey && !event.nativeEvent.isComposing) {
      event.preventDefault();
      void send(draft);
    }
  }

  function clearConversation() {
    if (requestInFlight.current) return;
    setHistory([]);
    setDraft("");
    setPending("");
    setError("");
    composer.current?.focus();
  }

  return (
    <div className={styles.layout}>
      <header className={styles.intro}>
        <div>
          <h2>Compare hedges and their trade-offs</h2>
          <p>Ask about downside protection, option costs, or how to review your trading journal.</p>
        </div>
        <svg className={styles.introChart} viewBox="0 0 280 96" aria-hidden="true">
          <path d="M0 28H280M0 52H280M0 76H280M50 8V96M105 8V96M160 8V96M215 8V96M270 8V96" />
          <polyline points="0,85 24,74 51,78 77,55 104,59 126,38 157,53 185,40 214,46 244,22 280,15" />
        </svg>
      </header>

      <section className={styles.topics} aria-labelledby="coach-topics">
        <h2 id="coach-topics">Suggested questions</h2>
        <div className={styles.promptList}>
          {STARTERS.map(({ label, question }) => (
            <button type="button" key={label} disabled={sending} onClick={() => void send(question)}>
              {label}<span aria-hidden="true">↗</span>
            </button>
          ))}
        </div>
      </section>

      <section className={styles.chat} aria-labelledby="coach-conversation">
        <header className={styles.chatHeader}>
          <h2 id="coach-conversation">Conversation</h2>
          {(history.length > 0 || pending) && (
            <button className="btn ghost small" type="button" disabled={sending} onClick={clearConversation}>
              New chat
            </button>
          )}
        </header>
        <div className={styles.log} ref={conversation} role="log" aria-label="Coach messages" tabIndex={0}>
          {!history.length && !pending && (
            <p className={styles.empty}>Choose a suggested question or ask your own.</p>
          )}
          {history.map(({ question, reply }, index) => (
            <div className={styles.exchange} key={index}>
              <Message text={question} fromUser />
              <Message text={reply} />
            </div>
          ))}
          {pending && <Message text={pending} fromUser />}
          {sending && (
            <div className={styles.typing} role="status" aria-label="Trading Coach is preparing a reply">
              <span aria-hidden="true" /><span aria-hidden="true" /><span aria-hidden="true" />
            </div>
          )}
          {error && (
            <div className={styles.error}>
              <p role="alert">{error}</p>
              <button className="btn ghost small" type="button" onClick={() => void send(pending)}>Retry</button>
            </div>
          )}
        </div>
        <form className={styles.composer} onSubmit={submit}>
          <label htmlFor="coach-question">Your question</label>
          <div className={styles.composerRow}>
            <textarea
              id="coach-question"
              ref={composer}
              value={draft}
              readOnly={sending}
              rows={2}
              maxLength={1000}
              placeholder="What would you like to understand?"
              onChange={(event) => setDraft(event.target.value)}
              onKeyDown={onComposerKey}
              aria-describedby="coach-note"
            />
            <button className="btn" type="submit" disabled={sending || !draft.trim()}>Send</button>
          </div>
          <p id="coach-note">Trading education. Messages are sent to Groq.</p>
        </form>
      </section>
    </div>
  );
}

function Message({ text, fromUser = false }: { text: string; fromUser?: boolean }) {
  return (
    <div className={fromUser ? styles.userMessage : styles.coachMessage}>
      <strong>{fromUser ? "You" : "Coach"}</strong>
      <p>{text}</p>
    </div>
  );
}
