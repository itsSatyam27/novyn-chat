export type MessageStatus = 'sending' | 'failed' | 'sent' | 'delivered' | 'seen';

export interface Attachment {
  url: string;
  name: string;
  mime: string;
  size: number;
  kind: 'image' | 'file' | 'audio' | 'video';
  encrypted?: boolean;
  encryptionVersion?: 1;
  iv?: string;
  senderPublicKey?: string;
  peerPublicKey?: string;
}

export interface Reaction {
  emoji: string;
  username: string;
}

export interface PollOption {
  id: string;
  text: string;
  votes: string[];
}

export interface Poll {
  id: string;
  question: string;
  options: PollOption[];
  totalVotes: number;
}

export type GameType = 'tictactoe' | 'rps' | 'connect4' | 'doodle' | 'numberclash' | 'updown';

export interface GameData {
  id: string;
  gameType: GameType;
  title: string;
  createdBy: string;
  opponent?: string;
  state: 'waiting' | 'in_progress' | 'finished';
  turn: string;
  winner?: string | 'draw';
  data: {
    board?: (string | null)[];
    playerX?: string;
    playerO?: string;
    player1?: string;
    player2?: string;
    p1Move?: 'rock' | 'paper' | 'scissors';
    p2Move?: 'rock' | 'paper' | 'scissors';
    round?: number;
    roundResolved?: boolean;
    winningLine?: number[];
    movesCount?: number;
    strokes?: Array<{ x1: number; y1: number; x2: number; y2: number }>;
    word?: string;
    guesses?: string[];
    target?: number;
    p1Number?: number;
    p2Number?: number;
    currentCard?: number;
    nextCard?: number;
    p1Prediction?: 'higher' | 'lower';
    p2Prediction?: 'higher' | 'lower';
  };
  lastMoveBy?: string;
  updatedAt?: number;
}

export interface Message {
  id: string;
  sender: string;
  receiver: string;
  text: string;
  timestamp: string | number;
  status: MessageStatus;
  deliveredAt?: string | number | null;
  seenAt?: string | number | null;
  sendError?: string;
  attachment?: Attachment | null;
  replyTo?: {
    id: string;
    sender: string;
    text: string;
    attachment?: Attachment | null;
  } | null;
  reactions?: Record<string, string[]>; // emoji -> [usernames]
  isVoice?: boolean;
  voiceDuration?: number;
  pinnedAt?: string | null;
  pinnedBy?: string;
  expiresAt?: string | null;
  poll?: Poll | null;
  game?: GameData | null;
  riddle?: {
    question: string;
    hint?: string;
    secret?: string;
    maxTries: 3 | 5;
    triesLeft: number;
    unlocked: boolean;
  } | null;
  ciphertext?: string;
  iv?: string;
  isEncrypted?: boolean;
}

export interface UserProfile {
  username: string;
  displayName?: string;
  email?: string;
  avatarId?: string;
  bio?: string;
  age?: string;
  gender?: string;
  online?: boolean;
  lastSeenAt?: string;
  presenceMode?: 'online' | 'away' | 'busy' | 'invisible' | 'dnd' | 'offline';
  publicKey?: string;
  retentionDays?: 0;
  callPrivacy?: 'everyone' | 'friends' | 'nobody';
  messagePrivacy?: 'everyone' | 'friends' | 'nobody';
  profilePhotoPrivacy?: 'everyone' | 'friends' | 'nobody';
  presencePrivacy?: 'everyone' | 'friends' | 'nobody';
  readReceiptsEnabled?: boolean;
  typingIndicatorsEnabled?: boolean;
  groupInvitePrivacy?: 'everyone' | 'friends' | 'nobody';
  friendRequestPrivacy?: 'everyone' | 'mutuals' | 'nobody';
  hasPassword?: boolean;
  isGoogleUser?: boolean;
  twoFactorEnabled?: boolean;
}

export interface Conversation {
  username: string;
  displayName: string;
  avatarId?: string;
  lastMessage?: Message;
  unreadCount: number;
  online: boolean;
  presence?: 'online' | 'away' | 'busy' | 'invisible' | 'dnd' | 'offline';
  lastSeenAt?: string;
  typing?: boolean;
  bio?: string;
  isGroup?: boolean;
  groupId?: string;
  memberCount?: number;
  owner?: string;
  members?: string[];
  publicKey?: string;
  /** Built-in private notes conversation addressed to the signed-in user. */
  isSelf?: boolean;
  /** False when this is a direct message thread without a friend connection. */
  isFriend?: boolean;
}

export interface FriendRequest {
  from: string;
  timestamp: string;
  displayName?: string;
}

export type ActiveTab = 'chats' | 'calls' | 'contacts' | 'settings';

export interface CallState {
  callId?: string;
  isActive: boolean;
  isIncoming: boolean;
  remoteUser: string;
  remoteDisplayName?: string;
  isVideo: boolean;
  isMuted: boolean;
  isCameraOff: boolean;
  isScreenSharing?: boolean;
  /** The other participant is presenting a display rather than their camera. */
  remoteIsScreenSharing?: boolean;
  status: 'idle' | 'calling' | 'ringing' | 'connected' | 'ended';
  localStream?: MediaStream | null;
  remoteStream?: MediaStream | null;
  /** Separate display stream when the peer adds a screen-share sender. */
  remoteScreenStream?: MediaStream | null;
}

export interface CallLog {
  id: string;
  partner: string;
  partnerDisplayName?: string;
  partnerAvatarId?: string;
  type: 'incoming' | 'outgoing' | 'missed';
  isVideo: boolean;
  timestamp: string | number;
  duration?: number;
}
