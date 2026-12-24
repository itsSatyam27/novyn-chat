import { getPreferredLocale, getPreferredTimeZone } from '../../services/regionalPreferences';
import React, { useState, useRef, useEffect, useLayoutEffect } from 'react';
import { motion, AnimatePresence } from 'framer-motion';
import { Message } from '../../types';
import {
  Check,
  FileText,
  CornerDownRight,
  MoreVertical,
  Edit2,
  Trash2,
  Reply,
  Smile,
  Copy,
  Forward,
  Pin,
  PinOff,
} from 'lucide-react';
import { VoicePlayer } from './VoicePlayer';
import { LinkPreviewCard, extractFirstUrl } from './LinkPreviewCard';
import { PollMessageBubble } from './PollMessageBubble';
import { GameMessageBubble } from './GameMessageBubble';
import { RiddleMessageBubble } from './RiddleMessageBubble';
import { triggerHaptic } from '../../services/capacitor';
import { ENCRYPTED_MESSAGE_PLACEHOLDER } from '../../services/messagePresentation';
import { decryptAttachmentBytes } from '../../services/e2ee';

interface MessageBubbleProps {
  message: Message;
  isMe: boolean;
  onReply: (message: Message) => void;
  onReaction: (messageId: string, emoji: string) => void;
  onMediaClick: (url: string) => void;
  onForward?: (message: Message) => void;
  onPin?: (messageId: string) => void;
  onUnpin?: (messageId: string) => void;
  onUnsend?: (messageId: string) => void;
  onEdit?: (messageId: string, newText: string) => void;
  onVotePoll?: (messageId: string, optionId: string) => void;
  onMoveGame?: (messageId: string, moveData: any) => void;
  onRematchGame?: (messageId: string) => void;
  onJumpToMessage?: (messageId: string) => void;
  currentUsername?: string;
  searchQuery?: string;
  isGroup?: boolean;
  grouped?: boolean;
  onRetry?: (id: string) => void;
}

const HEART_PATH =
  'M12 21 C10.3 19.8 2 14.5 2 8.6 C2 4.9 4.6 2.3 7.8 2.3 C9.8 2.3 11.1 3.3 12 4.7 C12.9 3.3 14.2 2.3 16.2 2.3 C19.4 2.3 22 4.9 22 8.6 C22 14.5 13.7 19.8 12 21 Z';

const HeartReceipt: React.FC<{ status: Message['status'] }> = ({ status }) => {
  const isSeen = status === 'seen';
  const isDelivered = status === 'delivered';
  const isSending = status === 'sending';
  const isDouble = isSeen || isDelivered;
  const width = isDouble ? 24 : 16;
  const heart = (
    transform: string,
    fill: string,
    stroke = 'none',
    strokeWidth = 0,
  ) => (
    <path
      key={transform}
      d={HEART_PATH}
      transform={transform}
      fill={fill}
      stroke={stroke}
      strokeWidth={strokeWidth}
      strokeLinejoin="round"
      strokeLinecap="round"
    />
  );

  return (
    <motion.svg
      aria-hidden="true"
      viewBox={isDouble ? '0 0 34 24' : '0 0 24 24'}
      width={width}
      height={16}
      fill="none"
      initial={isSeen ? { scale: 0.82 } : false}
      animate={{ scale: 1 }}
      transition={isSeen ? { type: 'spring', stiffness: 520, damping: 18 } : undefined}
      style={{ display: 'block', flex: '0 0 auto', overflow: 'visible' }}
    >
      {isSeen ? (
        <>
          {heart('translate(-1 1) scale(.88)', '#6849E8')}
          {heart('translate(10 1) scale(.88)', '#FF568D', '#FFFFFF', 1.8)}
        </>
      ) : isDelivered ? (
        <>
          {heart('translate(-1 1) scale(.88)', 'none', 'currentColor', 1.8)}
          {heart('translate(10 1) scale(.88)', 'none', 'currentColor', 1.8)}
        </>
      ) : (
        <path
          d={HEART_PATH}
          stroke="currentColor"
          strokeWidth="2"
          strokeDasharray={isSending ? '1.2 2.4' : undefined}
          fill="none"
          strokeLinejoin="round"
          strokeLinecap="round"
        />
      )}
    </motion.svg>
  );
};

const HighlightText: React.FC<{ text: string; query?: string }> = ({ text, query }) => {
  if (!query || !query.trim()) return <>{text}</>;
  const escaped = query.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
  const parts = text.split(new RegExp(`(${escaped})`, 'gi'));
  return (
    <>
      {parts.map((part, i) =>
        part.toLowerCase() === query.toLowerCase() ? (
          <mark
            key={i}
            style={{
              background: '#fef08a',
              color: '#000000',
              borderRadius: '2px',
              padding: '0 2px',
              fontWeight: 700,
            }}
          >
            {part}
          </mark>
        ) : (
          part
        )
      )}
    </>
  );
};


function trimMessageUrlPunctuation(value: string): string {
  let url = value.replace(/[.,!?;:]+$/, '');
  for (const [opening, closing] of [['(', ')'], ['[', ']'], ['{', '}']]) {
    while (url.endsWith(closing) &&
      url.split(opening).length - 1 < url.split(closing).length - 1) {
      url = url.slice(0, -1);
    }
  }
  return url;
}

const LinkedMessageText: React.FC<{ text: string; query?: string }> = ({ text, query }) => {
  const parts: React.ReactNode[] = [];
  const pattern = /https?:\/\/[^\s<>'"]+/gi;
  let cursor = 0;
  let index = 0;
  let match: RegExpExecArray | null;

  while ((match = pattern.exec(text)) !== null) {
    const rawUrl = match[0];
    const url = trimMessageUrlPunctuation(rawUrl);
    let validUrl = false;
    try {
      const parsed = new URL(url);
      validUrl = ['http:', 'https:'].includes(parsed.protocol) &&
        Boolean(parsed.hostname) && !parsed.username && !parsed.password;
    } catch {
      validUrl = false;
    }
    if (!validUrl) continue;

    const start = match.index;
    if (start > cursor) {
      parts.push(<HighlightText key={`text-${index}`} text={text.slice(cursor, start)} query={query} />);
    }
    parts.push(
      <a
        key={`url-${index}`}
        href={url}
        target="_blank"
        rel="noopener noreferrer"
        onClick={(event) => event.stopPropagation()}
        style={{ color: 'inherit', textDecoration: 'underline', fontWeight: 600, overflowWrap: 'anywhere' }}
      >
        {url}
      </a>,
    );
    const punctuation = rawUrl.slice(url.length);
    if (punctuation) parts.push(<span key={`punctuation-${index}`}>{punctuation}</span>);
    cursor = start + rawUrl.length;
    index += 1;
  }

  if (cursor < text.length || parts.length === 0) {
    parts.push(<HighlightText key="text-tail" text={text.slice(cursor)} query={query} />);
  }

  return <>{parts}</>;
};

const COMMON_REACTIONS = ['❤️', '👍', '😂', '😭', '🔥', '🎉', '😮'];

export const MessageBubble: React.FC<MessageBubbleProps> = ({
  message,
  isMe,
  onReply,
  onReaction,
  onMediaClick,
  onForward,
  onPin,
  onUnpin,
  onUnsend,
  onEdit,
  onVotePoll,
  onMoveGame,
  onRematchGame,
  onJumpToMessage,
  currentUsername,
  searchQuery,
  isGroup = false,
  grouped = false,
  onRetry,
}) => {
  const [showActionsMenu, setShowActionsMenu] = useState(false);
  const [mobileMenuPlacement, setMobileMenuPlacement] = useState<{ side: 'above' | 'below'; maxHeight: number } | null>(null);
  const [showReactions, setShowReactions] = useState(false);
  const [showEmojiPicker, setShowEmojiPicker] = useState(false);
  const [copied, setCopied] = useState(false);
  const [isEditing, setIsEditing] = useState(false);
  const [editText, setEditText] = useState(message.text || '');
  const [decryptedAttachmentUrl, setDecryptedAttachmentUrl] = useState<string | null>(null);
  const [attachmentDecrypting, setAttachmentDecrypting] = useState(false);
  const [attachmentDecryptError, setAttachmentDecryptError] = useState('');
  const containerRef = useRef<HTMLDivElement>(null);
  const actionsMenuRef = useRef<HTMLDivElement>(null);
  const lastTapRef = useRef<number>(0);
  const touchStartRef = useRef<{ x: number; y: number } | null>(null);

  useEffect(() => {
    const attachment = message.attachment;
    if (!attachment?.encrypted || !attachment.url) {
      setDecryptedAttachmentUrl(null);
      setAttachmentDecrypting(false);
      setAttachmentDecryptError('');
      return;
    }
    let active = true;
    let objectUrl: string | null = null;
    setDecryptedAttachmentUrl(null);
    setAttachmentDecryptError('');
    setAttachmentDecrypting(true);
    const load = async () => {
      const peerUsername = (isMe ? message.receiver : message.sender)?.toLowerCase() || '';
      const peerPublicKey = (isMe ? attachment.peerPublicKey : attachment.senderPublicKey) || '';
      if (!currentUsername || !peerUsername || !peerPublicKey || !attachment.iv) {
        throw new Error('The attachment encryption details are incomplete.');
      }
      const mediaUrl = new URL(attachment.url, window.location.origin);
      mediaUrl.searchParams.set('inline', '1');
      const response = await fetch(mediaUrl.toString(), { credentials: 'include' });
      if (!response.ok) throw new Error(`Media download failed (${response.status}).`);
      const ciphertext = new Uint8Array(await response.arrayBuffer());
      const clearBytes = await decryptAttachmentBytes(
        ciphertext, attachment.iv, peerUsername, peerPublicKey,
      );
      if (!clearBytes) throw new Error('This device could not decrypt the attachment.');
      const blob = new Blob([new Uint8Array(clearBytes).buffer as ArrayBuffer], { type: attachment.mime || 'application/octet-stream' });
      objectUrl = URL.createObjectURL(blob);
      if (active) setDecryptedAttachmentUrl(objectUrl);
      else URL.revokeObjectURL(objectUrl);
    };
    load().catch((error) => {
      if (active) setAttachmentDecryptError(error instanceof Error ? error.message : 'Could not decrypt attachment.');
    }).finally(() => {
      if (active) setAttachmentDecrypting(false);
    });
    return () => {
      active = false;
      if (objectUrl) URL.revokeObjectURL(objectUrl);
    };
  }, [message.id, message.sender, message.receiver, isMe, currentUsername,
      message.attachment?.url, message.attachment?.encrypted, message.attachment?.iv,
      message.attachment?.senderPublicKey, message.attachment?.peerPublicKey,
      message.attachment?.mime]);

  useLayoutEffect(() => {
    if (!showActionsMenu) {
      setMobileMenuPlacement(null);
      return;
    }

    const placeMenu = () => {
      const anchor = containerRef.current?.getBoundingClientRect();
      const menu = actionsMenuRef.current?.getBoundingClientRect();
      const messageViewport = containerRef.current?.closest('.messages-container')?.getBoundingClientRect();
      if (!anchor || !menu || !messageViewport) return;
      const above = Math.max(0, anchor.top - messageViewport.top - 8);
      const below = Math.max(0, messageViewport.bottom - anchor.bottom - 8);
      const side = above >= menu.height ? 'above' : below >= menu.height ? 'below' : above >= below ? 'above' : 'below';
      const maxHeight = Math.max(80, Math.floor(side === 'above' ? above : below));
      setMobileMenuPlacement((current) => current?.side === side && current.maxHeight === maxHeight ? current : { side, maxHeight });
    };

    placeMenu();
    window.addEventListener('resize', placeMenu);
    return () => window.removeEventListener('resize', placeMenu);
  }, [showActionsMenu]);

  const toggleActionsMenu = (e: React.MouseEvent) => {
    e.stopPropagation();
    triggerHaptic('light');
    setShowActionsMenu((prev) => !prev);
    setShowReactions(false);
  };

  // Keep menu open stably: close only on outside clicks
  useEffect(() => {
    if (!showActionsMenu && !showReactions) return;

    const handleOutsideClick = (e: MouseEvent | TouchEvent) => {
      if (containerRef.current && !containerRef.current.contains(e.target as Node)) {
        setShowActionsMenu(false);
        setShowReactions(false);
        setShowEmojiPicker(false);
      }
    };

    document.addEventListener('mousedown', handleOutsideClick);
    document.addEventListener('touchstart', handleOutsideClick);

    return () => {
      document.removeEventListener('mousedown', handleOutsideClick);
      document.removeEventListener('touchstart', handleOutsideClick);
    };
  }, [showActionsMenu, showReactions]);

  const handleCopy = async (e: React.MouseEvent) => {
    e.stopPropagation();
    const textToCopy =
      message.text ||
      (typeof message.attachment === 'string' ? message.attachment : message.attachment?.url) ||
      '';
    if (!textToCopy) return;

    let copiedOk = false;
    try {
      if (navigator.clipboard && window.isSecureContext) {
        await navigator.clipboard.writeText(textToCopy);
        copiedOk = true;
      }
    } catch (_) {}

    if (!copiedOk) {
      try {
        const textarea = document.createElement('textarea');
        textarea.value = textToCopy;
        textarea.style.position = 'fixed';
        textarea.style.left = '-9999px';
        textarea.style.top = '-9999px';
        textarea.style.opacity = '0';
        document.body.appendChild(textarea);
        textarea.focus();
        textarea.select();
        copiedOk = document.execCommand('copy');
        document.body.removeChild(textarea);
      } catch (_) {}
    }

    if (copiedOk) {
      setCopied(true);
      triggerHaptic('light');
      setTimeout(() => {
        setCopied(false);
        setShowActionsMenu(false);
      }, 800);
    }
  };

  const formatTime = (ts: string | number) => {
    try {
      const d = new Date(ts);
      return d.toLocaleTimeString(getPreferredLocale(), { timeZone: getPreferredTimeZone(), hour: '2-digit', minute: '2-digit' });
    } catch {
      return '';
    }
  };

  const renderStatus = () => {
    if (!isMe) return null;
    if (message.status === 'failed') {
      return <button type="button" className="message-retry" title={message.sendError} onClick={() => onRetry?.(message.id)}>Couldn’t send · Retry</button>;
    }
    const status = message.status || 'sent';
    const label = status === 'sending'
      ? 'Sending'
      : status === 'delivered'
        ? 'Delivered'
        : status === 'seen'
          ? `Seen${message.seenAt ? ` ${formatTime(message.seenAt)}` : ''}`
          : 'Sent';
    return (
      <span
        title={label}
        style={{
          display: 'inline-flex',
          alignItems: 'center',
          gap: '3px',
          marginLeft: '3px',
          color: 'var(--text-muted)',
          fontSize: '0.68rem',
          fontStyle: 'italic',
          lineHeight: 1,
          whiteSpace: 'nowrap',
        }}
      >
        <HeartReceipt key={status} status={status} />
        <span>{label}</span>
      </span>
    );
  };

  const isAudioMessage = Boolean(
    message.isVoice ||
      message.attachment?.kind === 'audio' ||
      message.attachment?.mime?.startsWith('audio/') ||
      message.attachment?.name?.endsWith('.webm') ||
      message.attachment?.name?.endsWith('.mp3') ||
      message.attachment?.name?.endsWith('.ogg') ||
      message.attachment?.name?.endsWith('.wav') ||
      message.attachment?.name?.endsWith('.m4a')
  );

  const encryptedAttachment = message.attachment?.encrypted === true;
  const attachmentUrl = encryptedAttachment ? decryptedAttachmentUrl : message.attachment?.url;
  const audioUrl = attachmentUrl;

  const handleDoubleClick = (e?: React.MouseEvent | React.TouchEvent) => {
    if (e) e.stopPropagation();
    triggerHaptic('medium');
    setShowReactions((prev) => !prev);
    setShowActionsMenu(false);
  };

  const handleTouchEnd = (e: React.TouchEvent) => {
    const start = touchStartRef.current;
    const touch = e.changedTouches[0];
    if (start && touch) {
      const horizontalDistance = touch.clientX - start.x;
      const verticalDistance = Math.abs(touch.clientY - start.y);
      if (horizontalDistance > 68 && verticalDistance < 48) {
        triggerHaptic('medium');
        onReply(message);
        touchStartRef.current = null;
        return;
      }
    }
    touchStartRef.current = null;
    const now = Date.now();
    if (now - lastTapRef.current < 320) {
      handleDoubleClick(e);
    }
    lastTapRef.current = now;
  };

  const handleSaveEdit = () => {
    const trimmed = editText.trim();
    if (!trimmed || trimmed === message.text) {
      setIsEditing(false);
      return;
    }
    onEdit?.(message.id, trimmed);
    setIsEditing(false);
    triggerHaptic('light');
  };

  return (
    <div
      ref={containerRef}
      id={`msg-${message.id}`}
      className={`bubble-row ${isMe ? 'me' : 'other'} ${grouped ? 'is-grouped' : ''}`}
      style={{ position: 'relative', display: 'flex', alignItems: 'flex-end', gap: '6px' }}
    >
      {/* 3-Dots Action Trigger Button on Left of 'Me' */}
      {isMe && (
        <button
          type="button"
          onClick={toggleActionsMenu}
          className="msg-action-trigger"
          style={{
            background: 'none',
            border: 'none',
            color: 'rgba(20, 52, 63, 0.45)',
            cursor: 'pointer',
            padding: '4px',
            borderRadius: '50%',
            display: 'flex',
            alignItems: 'center',
            justifyContent: 'center',
            marginBottom: '16px',
          }}
          aria-label="Message actions"
          title="Message actions"
        >
          <MoreVertical style={{ width: '16px', height: '16px' }} />
        </button>
      )}

      {/* Main Message Column */}
      <div className="msg-wrapper">
        <motion.div
          initial={{ opacity: 0, y: 8, scale: 0.96 }}
          animate={{ opacity: 1, y: 0, scale: 1 }}
          transition={{ duration: 0.2 }}
          onDoubleClick={handleDoubleClick}
          onTouchStart={(e) => {
            const touch = e.touches[0];
            touchStartRef.current = touch ? { x: touch.clientX, y: touch.clientY } : null;
          }}
          onTouchEnd={handleTouchEnd}
          className={`bubble ${isMe ? 'me' : 'other'} ${message.game ? 'game-bubble' : ''}`}
          style={{ position: 'relative', cursor: 'default' }}
          title="Double-tap for emoji reactions"
        >
          {/* 1. Floating Double-Tap Emoji Reaction Bar */}
          <AnimatePresence>
            {showReactions && (
              <motion.div
                initial={{ opacity: 0, scale: 0.85, y: 6 }}
                animate={{ opacity: 1, scale: 1, y: 0 }}
                exit={{ opacity: 0, scale: 0.85, y: 6 }}
                transition={{ duration: 0.15 }}
                onClick={(e) => e.stopPropagation()}
                style={{
                  position: 'absolute',
                  top: '-46px',
                  right: isMe ? '0' : 'auto',
                  left: isMe ? 'auto' : '0',
                  background: 'var(--bg-surface)',
                  border: '1px solid var(--border)',
                  borderRadius: '9999px',
                  padding: '5px 12px',
                  display: 'flex',
                  alignItems: 'center',
                  gap: '8px',
                  boxShadow: '0 12px 32px rgba(36, 76, 96, 0.1)',
                  zIndex: 50,
                }}
              >
                {COMMON_REACTIONS.map((emoji) => (
                  <button
                    key={emoji}
                    type="button"
                    onClick={(e) => {
                      e.stopPropagation();
                      triggerHaptic('light');
                      onReaction(message.id, emoji);
                      setShowReactions(false);
                    }}
                    style={{
                      background: 'none',
                      border: 'none',
                      fontSize: '1.2rem',
                      cursor: 'pointer',
                      padding: '2px 4px',
                      lineHeight: 1,
                      transition: 'transform 0.12s ease',
                    }}
                    onMouseEnter={(e) => (e.currentTarget.style.transform = 'scale(1.3)')}
                    onMouseLeave={(e) => (e.currentTarget.style.transform = 'scale(1)')}
                  >
                    {emoji}
                  </button>
                ))}
              </motion.div>
            )}
          </AnimatePresence>

          {/* 2. Floating Vertical Action Dropdown Menu */}
          <AnimatePresence>
            {showActionsMenu && (
              <motion.div
                ref={actionsMenuRef}
                className={`message-actions-menu ${isMe ? 'opens-left' : 'opens-right'}${mobileMenuPlacement ? ` viewport-opens-${mobileMenuPlacement.side}` : ''}`}
                initial={{ opacity: 0, scale: 0.97, y: 5 }}
                animate={{ opacity: 1, scale: 1, y: 0 }}
                exit={{ opacity: 0, scale: 0.98, y: 3 }}
                transition={{ duration: 0.2, ease: [0.22, 1, 0.36, 1] }}
                onClick={(e) => e.stopPropagation()}
                style={{
                  position: 'absolute',
                  top: isMe ? 'auto' : '0',
                  bottom: isMe ? '0' : 'auto',
                  right: isMe ? 'calc(100% + 10px)' : 'auto',
                  left: isMe ? 'auto' : 'calc(100% + 10px)',
                  margin: 0,
                  background: 'var(--bg-surface)',
                  border: '1px solid var(--border)',
                  borderRadius: '14px',
                  padding: '6px',
                  display: 'flex',
                  flexDirection: 'column',
                  gap: '2px',
                  minWidth: '160px',
                  boxShadow: '0 16px 36px rgba(36, 76, 96, 0.1), 0 0 0 1px rgba(255, 255, 255, 0.05)',
                  zIndex: 1000,
                  backdropFilter: 'blur(16px)',
                  '--message-menu-max-height': mobileMenuPlacement ? `${mobileMenuPlacement.maxHeight}px` : undefined,
                } as React.CSSProperties}
              >
                {/* Quick Reactions Bar at Top */}
                <div
                  style={{
                    display: 'flex',
                    alignItems: 'center',
                    justifyContent: 'space-between',
                    gap: '4px',
                    padding: '4px 6px 6px',
                    borderBottom: '1px solid var(--border)',
                    marginBottom: '4px',
                  }}
                >
                  {COMMON_REACTIONS.map((emoji) => (
                    <button
                      key={emoji}
                      type="button"
                      onClick={(e) => {
                        e.stopPropagation();
                        triggerHaptic('light');
                        onReaction(message.id, emoji);
                        setShowActionsMenu(false);
                      }}
                      style={{
                        background: 'none',
                        border: 'none',
                        fontSize: '1.15rem',
                        cursor: 'pointer',
                        padding: '2px',
                        lineHeight: 1,
                        transition: 'transform 0.12s ease',
                      }}
                      onMouseEnter={(e) => (e.currentTarget.style.transform = 'scale(1.35)')}
                      onMouseLeave={(e) => (e.currentTarget.style.transform = 'scale(1)')}
                    >
                      {emoji}
                    </button>
                  ))}
                </div>

                {/* Reply */}
                <button
                  type="button"
                  onClick={(e) => {
                    e.stopPropagation();
                    triggerHaptic('light');
                    onReply(message);
                    setShowActionsMenu(false);
                  }}
                  style={{
                    background: 'none',
                    border: 'none',
                    color: 'var(--text-main)',
                    cursor: 'pointer',
                    padding: '7px 10px',
                    borderRadius: '8px',
                    display: 'flex',
                    alignItems: 'center',
                    gap: '8px',
                    fontSize: '0.8rem',
                    fontWeight: 600,
                    width: '100%',
                    textAlign: 'left',
                    transition: 'background 0.15s ease',
                  }}
                  onMouseEnter={(e) => (e.currentTarget.style.background = 'rgba(255, 255, 255, 0.55)')}
                  onMouseLeave={(e) => (e.currentTarget.style.background = 'none')}
                >
                  <Reply style={{ width: '14px', height: '14px', color: '#0e9f8a' }} />
                  <span>Reply</span>
                </button>

                {/* Copy */}
                <button
                  type="button"
                  onClick={handleCopy}
                  style={{
                    background: 'none',
                    border: 'none',
                    color: copied ? '#0e9f8a' : 'var(--text-main)',
                    cursor: 'pointer',
                    padding: '7px 10px',
                    borderRadius: '8px',
                    display: 'flex',
                    alignItems: 'center',
                    gap: '8px',
                    fontSize: '0.8rem',
                    fontWeight: 600,
                    width: '100%',
                    textAlign: 'left',
                    transition: 'background 0.15s ease',
                  }}
                  onMouseEnter={(e) => (e.currentTarget.style.background = 'rgba(255, 255, 255, 0.55)')}
                  onMouseLeave={(e) => (e.currentTarget.style.background = 'none')}
                >
                  {copied ? (
                    <>
                      <Check style={{ width: '14px', height: '14px', color: '#0e9f8a' }} />
                      <span>Copied!</span>
                    </>
                  ) : (
                    <>
                      <Copy style={{ width: '14px', height: '14px', color: 'var(--text-muted)' }} />
                      <span>Copy Text</span>
                    </>
                  )}
                </button>

                {/* Forward */}
                {onForward && (
                  <button
                    type="button"
                    onClick={(e) => {
                      e.stopPropagation();
                      triggerHaptic('light');
                      onForward(message);
                      setShowActionsMenu(false);
                    }}
                    style={{
                      background: 'none',
                      border: 'none',
                      color: 'var(--text-main)',
                      cursor: 'pointer',
                      padding: '7px 10px',
                      borderRadius: '8px',
                      display: 'flex',
                      alignItems: 'center',
                      gap: '8px',
                      fontSize: '0.8rem',
                      fontWeight: 600,
                      width: '100%',
                      textAlign: 'left',
                      transition: 'background 0.15s ease',
                    }}
                    onMouseEnter={(e) => (e.currentTarget.style.background = 'rgba(255, 255, 255, 0.55)')}
                    onMouseLeave={(e) => (e.currentTarget.style.background = 'none')}
                  >
                    <Forward style={{ width: '14px', height: '14px', color: '#2569b2' }} />
                    <span>Forward</span>
                  </button>
                )}

                {/* Pin / Unpin */}
                {(onPin || onUnpin) && (
                  <button
                    type="button"
                    onClick={(e) => {
                      e.stopPropagation();
                      triggerHaptic('light');
                      if (message.pinnedAt) {
                        onUnpin?.(message.id);
                      } else {
                        onPin?.(message.id);
                      }
                      setShowActionsMenu(false);
                    }}
                    style={{
                      background: 'none',
                      border: 'none',
                      color: 'var(--text-main)',
                      cursor: 'pointer',
                      padding: '7px 10px',
                      borderRadius: '8px',
                      display: 'flex',
                      alignItems: 'center',
                      gap: '8px',
                      fontSize: '0.8rem',
                      fontWeight: 600,
                      width: '100%',
                      textAlign: 'left',
                      transition: 'background 0.15s ease',
                    }}
                    onMouseEnter={(e) => (e.currentTarget.style.background = 'rgba(255, 255, 255, 0.55)')}
                    onMouseLeave={(e) => (e.currentTarget.style.background = 'none')}
                  >
                    {message.pinnedAt ? (
                      <>
                        <PinOff style={{ width: '14px', height: '14px', color: '#a86d0b' }} />
                        <span>Unpin</span>
                      </>
                    ) : (
                      <>
                        <Pin style={{ width: '14px', height: '14px', color: '#a86d0b' }} />
                        <span>Pin</span>
                      </>
                    )}
                  </button>
                )}

                {/* Edit (if sent by me and is text) */}
                {isMe && message.text && !isAudioMessage && !message.isEncrypted && (
                  <button
                    type="button"
                    onClick={(e) => {
                      e.stopPropagation();
                      setIsEditing(true);
                      setShowActionsMenu(false);
                    }}
                    style={{
                      background: 'none',
                      border: 'none',
                      color: 'var(--text-main)',
                      cursor: 'pointer',
                      padding: '7px 10px',
                      borderRadius: '8px',
                      display: 'flex',
                      alignItems: 'center',
                      gap: '8px',
                      fontSize: '0.8rem',
                      fontWeight: 600,
                      width: '100%',
                      textAlign: 'left',
                      transition: 'background 0.15s ease',
                    }}
                    onMouseEnter={(e) => (e.currentTarget.style.background = 'rgba(255, 255, 255, 0.55)')}
                    onMouseLeave={(e) => (e.currentTarget.style.background = 'none')}
                  >
                    <Edit2 style={{ width: '14px', height: '14px', color: '#087fac' }} />
                    <span>Edit</span>
                  </button>
                )}

                {/* Unsend (if sent by me) */}
                {isMe && onUnsend && (
                  <button
                    type="button"
                    onClick={(e) => {
                      e.stopPropagation();
                      triggerHaptic('medium');
                      onUnsend(message.id);
                      setShowActionsMenu(false);
                    }}
                    style={{
                      background: 'none',
                      border: 'none',
                      color: '#bd3750',
                      cursor: 'pointer',
                      padding: '7px 10px',
                      borderRadius: '8px',
                      display: 'flex',
                      alignItems: 'center',
                      gap: '8px',
                      fontSize: '0.8rem',
                      fontWeight: 600,
                      width: '100%',
                      textAlign: 'left',
                      transition: 'background 0.15s ease',
                    }}
                    onMouseEnter={(e) => (e.currentTarget.style.background = 'rgba(239, 68, 68, 0.12)')}
                    onMouseLeave={(e) => (e.currentTarget.style.background = 'none')}
                  >
                    <Trash2 style={{ width: '14px', height: '14px', color: '#ef4444' }} />
                    <span>Unsend</span>
                  </button>
                )}
              </motion.div>
            )}
          </AnimatePresence>

          {/* Group Sender Name */}
          {isGroup && !isMe && !grouped && (
            <div
              style={{
                fontSize: '0.74rem',
                fontWeight: 800,
                color: '#078779',
                marginBottom: '4px',
                display: 'flex',
                alignItems: 'center',
                gap: '4px',
              }}
            >
              @{message.sender}
            </div>
          )}

          {/* Reply Context Header */}
          {message.replyTo && (
            <div
              onClick={(e) => {
                e.stopPropagation();
                triggerHaptic('light');
                const targetId = message.replyTo?.id;
                if (targetId) {
                  onJumpToMessage?.(targetId);
                }
              }}
              style={{
                padding: '6px 10px',
                borderRadius: '8px',
                borderLeft: isMe ? '3px solid rgba(0,0,0,0.4)' : '3px solid #10b981',
                background: isMe ? 'rgba(23, 66, 78, 0.03)' : 'rgba(23, 66, 78, 0.0625)',
                fontSize: '0.75rem',
                marginBottom: '8px',
                minWidth: 0,
                maxWidth: '100%',
                cursor: 'pointer',
                transition: 'background 0.15s ease',
              }}
              title="Click to jump to original message"
            >
              <div style={{ fontWeight: 700, display: 'flex', alignItems: 'center', gap: '4px', marginBottom: '2px' }}>
                <CornerDownRight style={{ width: '12px', height: '12px' }} />
                {message.replyTo.sender?.toLowerCase() === currentUsername?.toLowerCase()
                  ? 'You'
                  : message.replyTo.sender || 'Original message'}
              </div>
              <div style={{ opacity: 0.85, display: '-webkit-box', WebkitBoxOrient: 'vertical', WebkitLineClamp: 2, overflow: 'hidden', whiteSpace: 'normal', overflowWrap: 'anywhere', lineHeight: 1.35 }}>
                {message.replyTo.attachment?.kind === 'image'
                  ? '📷 [Image]'
                  : message.replyTo.attachment?.kind === 'audio'
                  ? '🎤 [Voice Message]'
                  : message.replyTo.text === ENCRYPTED_MESSAGE_PLACEHOLDER
                  ? 'Original message'
                  : message.replyTo.text || '[Attachment]'}
              </div>
            </div>
          )}

          {/* 1. Image Attachment */}
          {message.attachment && (message.attachment.kind === 'image' || message.attachment.mime?.startsWith('image/')) && (
            <div
              style={{ marginBottom: '6px', borderRadius: '12px', overflow: 'hidden', cursor: attachmentUrl ? 'pointer' : 'default', minHeight: attachmentUrl ? undefined : '72px', display: attachmentUrl ? undefined : 'grid', placeItems: 'center', background: 'rgba(120,120,120,0.08)', padding: attachmentUrl ? 0 : '12px' }}
              onClick={() => attachmentUrl && onMediaClick(attachmentUrl)}
            >
              {attachmentUrl ? (
                <img
                  src={attachmentUrl}
                  alt={message.attachment.name}
                  style={{ maxHeight: '240px', width: '100%', objectFit: 'cover', borderRadius: '12px' }}
                />
              ) : (
                <span style={{ fontSize: '0.75rem', color: 'var(--text-muted)' }}>
                  {attachmentDecrypting ? 'Decrypting secure image…' : attachmentDecryptError || 'Secure image unavailable'}
                </span>
              )}
            </div>
          )}

          {/* 2. Built-in Voice Audio Player */}
          {isAudioMessage && audioUrl && (
            <VoicePlayer url={audioUrl} isMe={isMe} duration={message.voiceDuration} />
          )}
          {isAudioMessage && encryptedAttachment && !audioUrl && (
            <div style={{ fontSize: '0.75rem', color: 'var(--text-muted)', marginBottom: '6px' }}>
              {attachmentDecrypting ? 'Decrypting secure voice message…' : attachmentDecryptError || 'Secure voice message unavailable'}
            </div>
          )}

          {/* 3. Document / File Attachment */}
          {!isAudioMessage && encryptedAttachment && !attachmentUrl && (
            <div style={{ fontSize: '0.75rem', color: 'var(--text-muted)', marginBottom: '6px' }}>
              {attachmentDecrypting ? 'Decrypting secure attachment…' : attachmentDecryptError || 'Secure attachment unavailable'}
            </div>
          )}
          {!isAudioMessage && message.attachment && (message.attachment.kind === 'file' || !message.attachment.mime?.startsWith('image/')) && (
            <a
              href={attachmentUrl || undefined}
              target="_blank"
              rel="noopener noreferrer"
              style={{
                display: 'flex',
                alignItems: 'center',
                gap: '10px',
                padding: '8px 12px',
                borderRadius: '10px',
                background: isMe ? 'rgba(23, 66, 78, 0.025)' : 'rgba(23, 66, 78, 0.05)',
                textDecoration: 'none',
                color: isMe ? '#022c22' : 'var(--text-main)',
                fontSize: '0.8rem',
                marginBottom: '6px',
                fontWeight: 600,
              }}
            >
              <FileText style={{ width: '20px', height: '20px', color: isMe ? '#022c22' : '#078779' }} />
              <span style={{ overflow: 'hidden', textOverflow: 'ellipsis', whiteSpace: 'nowrap' }}>
                {message.attachment.name}
              </span>
            </a>
          )}

          {/* 4. Message Text / Inline Edit */}
          {isEditing ? (
            <div style={{ marginTop: '4px' }}>
              <input
                type="text"
                value={editText}
                onChange={(e) => setEditText(e.target.value)}
                onKeyDown={(e) => {
                  if (e.key === 'Enter') handleSaveEdit();
                  if (e.key === 'Escape') setIsEditing(false);
                }}
                autoFocus
                style={{
                  width: '100%',
                  background: isMe ? 'rgba(23, 66, 78, 0.0375)' : 'rgba(23, 66, 78, 0.0625)',
                  border: '1px solid var(--border)',
                  borderRadius: '8px',
                  padding: '6px 8px',
                  color: isMe ? '#022c22' : 'var(--text-main)',
                  fontSize: '0.85rem',
                  outline: 'none',
                  marginBottom: '6px',
                  fontWeight: 600,
                }}
              />
              <div style={{ display: 'flex', justifyContent: 'flex-end', gap: '6px' }}>
                <button
                  type="button"
                  onClick={() => setIsEditing(false)}
                  style={{ background: 'none', border: 'none', color: isMe ? '#022c22' : 'var(--text-muted)', fontSize: '0.72rem', cursor: 'pointer' }}
                >
                  Cancel
                </button>
                <button
                  type="button"
                  onClick={handleSaveEdit}
                  style={{ background: 'var(--primary)', border: 'none', color: 'var(--text-on-primary)', fontSize: '0.72rem', fontWeight: 700, padding: '2px 8px', borderRadius: '4px', cursor: 'pointer' }}
                >
                  Save
                </button>
              </div>
            </div>
          ) : message.riddle ? (
            <RiddleMessageBubble message={message} isMe={isMe} />
          ) : message.poll ? (
            <PollMessageBubble
              poll={message.poll}
              messageId={message.id}
              isMe={isMe}
              currentUsername={currentUsername}
              onVote={onVotePoll || (() => {})}
            />
          ) : message.game ? (
            <GameMessageBubble
              game={message.game}
              messageId={message.id}
              isMe={isMe}
              currentUsername={currentUsername}
              onMove={onMoveGame || (() => {})}
              onRematch={onRematchGame}
            />
          ) : (
            message.text &&
            !(message.attachment && /^\[(?:image|video|file|attachment)\]$/i.test(message.text.trim())) &&
            (!isAudioMessage || message.text !== '[Voice Message]') && (
              <div>
                <div style={{ wordBreak: 'break-word', whiteSpace: 'pre-wrap' }}>
                  <LinkedMessageText text={message.text} query={searchQuery} />
                </div>
                {extractFirstUrl(message.text) && (
                  <LinkPreviewCard url={extractFirstUrl(message.text)!} />
                )}
              </div>
            )
          )}

          {/* Reaction Badge Floating on Bottom Right Corner */}
          {message.reactions && Object.keys(message.reactions).length > 0 && (
            <div
              className="bubble-reaction-badge"
              onClick={(e) => {
                e.stopPropagation();
                triggerHaptic('light');
                setShowReactions((prev) => !prev);
              }}
            >
              {Object.entries(message.reactions).map(([emoji, users]) =>
                users.length > 0 ? (
                  <span key={emoji}>
                    {emoji} {users.length > 1 ? users.length : ''}
                  </span>
                ) : null
              )}
            </div>
          )}
        </motion.div>

        {/* Outer Timestamp & Status underneath the bubble */}
        <div className="bubble-meta-outside">
          {message.pinnedAt && (
            <span title="Pinned message" style={{ display: 'flex', alignItems: 'center' }}>
              <Pin style={{ width: '11px', height: '11px', color: '#a86d0b', marginRight: '2px' }} />
            </span>
          )}
          {(!isMe || message.status === 'failed') && (
            <span>{formatTime(message.timestamp)}</span>
          )}
          {renderStatus()}
        </div>
      </div>

      {/* 3-Dots Action Trigger on Right of 'Other' message */}
      {!isMe && (
        <button
          type="button"
          onClick={toggleActionsMenu}
          className="msg-action-trigger"
          style={{
            background: 'none',
            border: 'none',
            color: 'rgba(20, 52, 63, 0.45)',
            cursor: 'pointer',
            padding: '4px',
            borderRadius: '50%',
            display: 'flex',
            alignItems: 'center',
            justifyContent: 'center',
            marginBottom: '16px',
          }}
          aria-label="Message actions (Reply, React)"
          title="Message actions (Reply, React)"
        >
          <MoreVertical style={{ width: '16px', height: '16px' }} />
        </button>
      )}
    </div>
  );
};
