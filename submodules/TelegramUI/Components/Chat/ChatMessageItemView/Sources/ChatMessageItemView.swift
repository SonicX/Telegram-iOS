import SGSimpleSettings
import Foundation
import UIKit
import AsyncDisplayKit
import Display
import Postbox
import TelegramCore
import AccountContext
import LocalizedPeerData
import ContextUI
import ChatListUI
import TelegramPresentationData
import SwiftSignalKit
import ChatControllerInteraction
import ChatMessageItemCommon
import TextFormat
import ChatMessageItem
import ChatMessageTransitionNode
import AnimatedStickerNode
import TelegramAnimatedStickerNode
import LottieMetal

public func chatMessageItemLayoutConstants(_ constants: (ChatMessageItemLayoutConstants, ChatMessageItemLayoutConstants), params: ListViewItemLayoutParams, presentationData: ChatPresentationData) -> ChatMessageItemLayoutConstants {
    var result: ChatMessageItemLayoutConstants
    if params.width > 680.0 {
        result = constants.1
    } else {
        result = constants.0
    }
    result.image.defaultCornerRadius = presentationData.chatBubbleCorners.mainRadius
    result.image.mergedCornerRadius = (presentationData.chatBubbleCorners.mergeBubbleCorners && result.image.defaultCornerRadius >= 10.0) ?  presentationData.chatBubbleCorners.auxiliaryRadius : presentationData.chatBubbleCorners.mainRadius
    let minRadius: CGFloat = 4.0
    let maxRadius: CGFloat = 16.0
    let radiusTransition = (presentationData.chatBubbleCorners.mainRadius - minRadius) / (maxRadius - minRadius)
    let minInset: CGFloat = result.text.bubbleInsets.left
    let maxInset: CGFloat = 11.0
    let textInset: CGFloat = min(maxInset, ceil(maxInset * radiusTransition + minInset * (1.0 - radiusTransition)))
    result.text.bubbleInsets.left = textInset
    result.text.bubbleInsets.right = textInset
    result.instantVideo.dimensions = params.width > 320.0 ? constants.1.instantVideo.dimensions : constants.0.instantVideo.dimensions
    return result
}

public enum ChatMessageItemBottomNeighbor {
    case none
    case merged(semi: Bool)
}

private let voiceMessageDurationFormatter: DateComponentsFormatter = {
    let formatter = DateComponentsFormatter()
    formatter.unitsStyle = .spellOut
    formatter.allowedUnits = [.minute, .second]
    return formatter
}()

private let musicDurationFormatter: DateComponentsFormatter = {
    let formatter = DateComponentsFormatter()
    formatter.unitsStyle = .spellOut
    formatter.allowedUnits = [.hour, .minute, .second]
    return formatter
}()

private let fileSizeFormatter: ByteCountFormatter = {
    let formatter = ByteCountFormatter()
    formatter.allowsNonnumericFormatting = true
    return formatter
}()

public enum ChatMessageAccessibilityCustomActionType {
    case reply
    case options
    case comments
    case reactions
    /// Информационный пункт цепочки свайпа вниз (VO-ротор действий):
    /// только озвучивается, активация — no-op. Используется блоком
    /// «Реакции и просмотры» (заголовок и счётчик просмотров).
    case info
    /// Пункт-реакция блока «Реакции и просмотры»: двойной тап ставит/снимает
    /// эту реакцию на сообщении (через updateMessageReaction — тот же путь,
    /// что и выбор в контекстном меню).
    case toggleReaction(MessageReaction.Reaction)
    /// Быстрое действие сообщения («Ответить», «Скопировать», «Закрепить»,
    /// «Переслать», «Выделить», «Удалить») — замыкание сформировано
    /// чат-контроллером (accessibilityMessageQuickActions), активация
    /// просто выполняет его.
    case perform(() -> Void)
    /// Кнопка инлайн-клавиатуры бота под сообщением («Подписаться», «Открыть»…):
    /// под VoiceOver сообщение — один элемент, и сами кнопки недостижимы.
    case messageButton(ReplyMarkupButton)
}

public final class ChatMessageAccessibilityCustomAction: UIAccessibilityCustomAction {
    public let action: ChatMessageAccessibilityCustomActionType
    
    public init(name: String, target: Any?, selector: Selector, action: ChatMessageAccessibilityCustomActionType) {
        self.action = action
        
        super.init(name: name, target: target, selector: selector)
    }
}

public final class ChatMessageAccessibilityData {
    public let label: String?
    public let value: String?
    public let hint: String?
    public let traits: UIAccessibilityTraits
    public let customActions: [ChatMessageAccessibilityCustomAction]?
    public let singleUrl: String?
    /// VoiceOver-ротор «Ссылки»: все ссылки из текста сообщения (и всех
    /// сообщений альбома) — название, адрес для озвучки, URL для открытия.
    public let rotorLinks: [(title: String, value: String?, url: String)]
    /// VoiceOver-ротор «Вложения»: файлы поста из нескольких вложений.
    public let rotorAttachments: [(title: String, messageId: MessageId)]
    
    public init(item: ChatMessageItem, isSelected: Bool?) {
        var hint: String?
        var traits: UIAccessibilityTraits = []
        var singleUrl: String?
        
        var customActions: [ChatMessageAccessibilityCustomAction] = []
        
        let isIncoming = item.message.effectivelyIncoming(item.context.account.peerId)
        var announceIncomingAuthors = false
        if let peer = item.message.peers[item.message.id.peerId] {
            if peer is TelegramGroup {
                announceIncomingAuthors = true
            } else if let channel = peer as? TelegramChannel, case .group = channel.info {
                announceIncomingAuthors = true
            }
        }
        
        let dataForMessage: (Message, Bool) -> (String, String) = { message, isReply -> (String, String) in
            var label: String = ""
            var value: String = ""
            
            if let chatPeer = message.peers[item.message.id.peerId] {
                let authorName = message.author.flatMap(EnginePeer.init)?.displayTitle(strings: item.presentationData.strings, displayOrder: item.presentationData.nameDisplayOrder)
                
                let (_, _, messageText, _, _) = chatListItemStrings(strings: item.presentationData.strings, nameDisplayOrder: item.presentationData.nameDisplayOrder, dateTimeFormat: item.presentationData.dateTimeFormat, contentSettings: item.context.currentContentSettings.with { $0 }, messages: [EngineMessage(message)], chatPeer: EngineRenderedPeer(peer: EnginePeer(chatPeer)), accountPeerId: item.context.account.peerId)
                
                var text = messageText
                
                loop: for media in message.media {
                    if let _ = media as? TelegramMediaImage {
                        traits.insert(.image)
                        if isIncoming {
                            if announceIncomingAuthors, let authorName = authorName {
                                label = item.presentationData.strings.VoiceOver_Chat_PhotoFrom(authorName).string
                            } else {
                                label = item.presentationData.strings.VoiceOver_Chat_Photo
                            }
                        } else {
                            label = item.presentationData.strings.VoiceOver_Chat_YourPhoto
                        }
                        text = ""
                        if !message.text.isEmpty {
                            text.append("\n")
                            
                            text.append(item.presentationData.strings.VoiceOver_Chat_Caption(message.text).string)
                        }
                    } else if let file = media as? TelegramMediaFile {
                        var isSpecialFile = false
                        
                        let isVideo = file.isInstantVideo
                        
                        for attribute in file.attributes {
                            switch attribute {
                                case let .Sticker(displayText, _, _):
                                    isSpecialFile = true
                                    text = displayText
                                    if file.mimeType == "application/x-tgsticker" {
                                        if isIncoming {
                                            if announceIncomingAuthors, let authorName = authorName {
                                                label = item.presentationData.strings.VoiceOver_Chat_AnimatedStickerFrom(authorName).string
                                            } else {
                                                label = item.presentationData.strings.VoiceOver_Chat_AnimatedSticker
                                            }
                                        } else {
                                            label = item.presentationData.strings.VoiceOver_Chat_YourAnimatedSticker
                                        }
                                    } else {
                                        if isIncoming {
                                            if announceIncomingAuthors, let authorName = authorName {
                                                label = item.presentationData.strings.VoiceOver_Chat_StickerFrom(authorName).string
                                            } else {
                                                label = item.presentationData.strings.VoiceOver_Chat_Sticker
                                            }
                                        } else {
                                            label = item.presentationData.strings.VoiceOver_Chat_YourSticker
                                        }
                                    }
                                case let .Audio(isVoice, duration, title, performer, _):
                                    if isVideo {
                                        continue
                                    }
                                    isSpecialFile = true
                                    if isSelected == nil {
                                        hint = item.presentationData.strings.VoiceOver_Chat_PlayHint
                                    }
                                    traits.insert(.startsMediaSession)
                                    if isVoice {
                                        let durationString = voiceMessageDurationFormatter.string(from: Double(duration)) ?? ""
                                        if isIncoming {
                                            if announceIncomingAuthors, let authorName = authorName {
                                                label = item.presentationData.strings.VoiceOver_Chat_VoiceMessageFrom(authorName).string
                                            } else {
                                                label = item.presentationData.strings.VoiceOver_Chat_VoiceMessage
                                            }
                                        } else {
                                            label = item.presentationData.strings.VoiceOver_Chat_YourVoiceMessage
                                        }
                                        text = item.presentationData.strings.VoiceOver_Chat_Duration(durationString).string
                                    } else {
                                        let durationString = musicDurationFormatter.string(from: Double(duration)) ?? ""
                                        if isIncoming {
                                            if announceIncomingAuthors, let authorName = authorName {
                                                label = item.presentationData.strings.VoiceOver_Chat_MusicFrom(authorName).string
                                            } else {
                                                label = item.presentationData.strings.VoiceOver_Chat_Music
                                            }
                                        } else {
                                            label = item.presentationData.strings.VoiceOver_Chat_YourMusic
                                        }
                                        let performer = performer ?? "Unknown"
                                        let title = title ?? "Unknown"
                                        
                                        text = item.presentationData.strings.VoiceOver_Chat_MusicTitle(title, performer).string
                                        text.append(item.presentationData.strings.VoiceOver_Chat_Duration(durationString).string)
                                    }
                                case let .Video(duration, _, flags, _, _, _):
                                    isSpecialFile = true
                                    if isSelected == nil {
                                        hint = item.presentationData.strings.VoiceOver_Chat_PlayHint
                                    }
                                    traits.insert(.startsMediaSession)
                                    let durationString = voiceMessageDurationFormatter.string(from: Double(duration)) ?? ""
                                    if flags.contains(.instantRoundVideo) {
                                        if isIncoming {
                                            if announceIncomingAuthors, let authorName = authorName {
                                                label = item.presentationData.strings.VoiceOver_Chat_VideoMessageFrom(authorName).string
                                            } else {
                                                label = item.presentationData.strings.VoiceOver_Chat_VideoMessage
                                            }
                                        } else {
                                            label = item.presentationData.strings.VoiceOver_Chat_YourVideoMessage
                                        }
                                    } else {
                                        if isIncoming {
                                            if announceIncomingAuthors, let authorName = authorName {
                                                label = item.presentationData.strings.VoiceOver_Chat_VideoFrom(authorName).string
                                            } else {
                                                label = item.presentationData.strings.VoiceOver_Chat_Video
                                            }
                                        } else {
                                            label = item.presentationData.strings.VoiceOver_Chat_YourVideo
                                        }
                                    }
                                    text = item.presentationData.strings.VoiceOver_Chat_Duration(durationString).string
                                default:
                                    break
                            }
                        }
                        if !isSpecialFile {
                            if isSelected == nil {
                                hint = item.presentationData.strings.VoiceOver_Chat_OpenHint
                            }
                            let sizeString = fileSizeFormatter.string(fromByteCount: Int64(file.size ?? 0))
                            if isIncoming {
                                if announceIncomingAuthors, let authorName = authorName {
                                    label = item.presentationData.strings.VoiceOver_Chat_FileFrom(authorName).string
                                } else {
                                    label = item.presentationData.strings.VoiceOver_Chat_File
                                }
                            } else {
                                label = item.presentationData.strings.VoiceOver_Chat_YourFile
                            }
                            text = "\(file.fileName ?? ""). "
                            text.append(item.presentationData.strings.VoiceOver_Chat_Size(sizeString).string)
                        }
                        if !message.text.isEmpty {
                            text.append("\n")
                            text.append(item.presentationData.strings.VoiceOver_Chat_Caption(message.text).string)
                        }
                        break loop
                    } else if let webpage = media as? TelegramMediaWebpage, case let .Loaded(content) = webpage.content {
                        var contentText = item.presentationData.strings.VoiceOver_Chat_PagePreview + ". "
                        if let title = content.title, !title.isEmpty {
                            contentText.append(item.presentationData.strings.VoiceOver_Chat_Title(title).string)
                            contentText.append(". ")
                        }
                        if let text = content.text, !text.isEmpty {
                            contentText.append(text)
                        }
                        text = "\(message.text)\n\(contentText)"
                    } else if let contact = media as? TelegramMediaContact {
                        if isIncoming {
                            if announceIncomingAuthors, let authorName = authorName {
                                label = item.presentationData.strings.VoiceOver_Chat_ContactFrom(authorName).string
                            } else {
                                label = item.presentationData.strings.VoiceOver_Chat_Contact
                            }
                        } else {
                            label = item.presentationData.strings.VoiceOver_Chat_YourContact
                        }
                        var displayName = ""
                        if !contact.firstName.isEmpty {
                            displayName.append(contact.firstName)
                        }
                        if !contact.lastName.isEmpty {
                            if !displayName.isEmpty {
                                displayName.append(" ")
                            }
                            displayName.append(contact.lastName)
                        }
                        var phoneNumbersString = ""
                        var phoneNumberCount = 0
                        var emailAddressesString = ""
                        var emailAddressCount = 0
                        var organizationString = ""
                        if let vCard = contact.vCardData, let vCardData = vCard.data(using: .utf8), let contactData = DeviceContactExtendedData(vcard: vCardData) {
                            if displayName.isEmpty && !contactData.organization.isEmpty {
                                displayName = contactData.organization
                            }
                            if !contactData.basicData.phoneNumbers.isEmpty {
                                for phone in contactData.basicData.phoneNumbers {
                                    if !phoneNumbersString.isEmpty {
                                        phoneNumbersString.append(", ")
                                    }
                                    for c in phone.value {
                                        phoneNumbersString.append(c)
                                        phoneNumbersString.append(" ")
                                    }
                                    phoneNumberCount += 1
                                }
                            } else {
                                for c in contact.phoneNumber {
                                    phoneNumbersString.append(c)
                                    phoneNumbersString.append(" ")
                                }
                                phoneNumberCount += 1
                            }
                            
                            for email in contactData.emailAddresses {
                                if !emailAddressesString.isEmpty {
                                    emailAddressesString.append(", ")
                                }
                                emailAddressesString.append("\(email.value)")
                                emailAddressCount += 1
                            }
                            if !contactData.organization.isEmpty && displayName != contactData.organization {
                                organizationString = contactData.organization
                            }
                        } else {
                            phoneNumbersString.append("\(contact.phoneNumber)")
                        }
                        text = "\(displayName)."
                        if !phoneNumbersString.isEmpty {
                            if phoneNumberCount > 1 {
                                text.append(item.presentationData.strings.VoiceOver_Chat_ContactPhoneNumberCount(Int32(phoneNumberCount)))
                                text.append(": ")
                            } else {
                                text.append(item.presentationData.strings.VoiceOver_Chat_ContactPhoneNumber)
                            }
                            text.append("\(phoneNumbersString). ")
                        }
                        if !emailAddressesString.isEmpty {
                            if emailAddressCount > 1 {
                                text.append(item.presentationData.strings.VoiceOver_Chat_ContactEmailCount(Int32(emailAddressCount)))
                                text.append(": ")
                            } else {
                                text.append(item.presentationData.strings.VoiceOver_Chat_ContactEmail)
                                text.append(": ")
                            }
                            text.append("\(emailAddressesString). ")
                        }
                        if !organizationString.isEmpty {
                            text.append(item.presentationData.strings.VoiceOver_Chat_ContactOrganization(organizationString).string)
                            text.append(".")
                        }
                    } else if let poll = media as? TelegramMediaPoll {
                        // VoiceOver: тип опроса по факту (раньше всегда звучало
                        // «Анонимный опрос»), все отмеченные варианты, верный
                        // ответ викторины, дедлайн как закрытие.
                        let isRu = isRussianBaseLanguage(item: item)
                        let strings = item.presentationData.strings
                        let isClosed = isPollEffectivelyClosed(message: item.message, poll: poll)
                        let kindLabel: String
                        switch (poll.kind, poll.publicity) {
                        case (.quiz, .anonymous):
                            kindLabel = strings.MessagePoll_LabelAnonymousQuiz
                        case (.quiz, .public):
                            kindLabel = strings.MessagePoll_LabelQuiz
                        case (.poll, .anonymous):
                            kindLabel = strings.MessagePoll_LabelAnonymous
                        case (.poll, .public):
                            kindLabel = strings.MessagePoll_LabelPoll
                        }
                        if isIncoming {
                            if announceIncomingAuthors, let authorName = authorName {
                                label = "\(kindLabel), \(authorName)"
                            } else {
                                label = kindLabel
                            }
                        } else {
                            label = "\(kindLabel), \(isRu ? "ваш" : "yours")"
                        }
                        
                        var optionVoterCount: [Int: Int32] = [:]
                        var maxOptionVoterCount: Int32 = 0
                        var totalVoterCount: Int32 = 0
                        let voters: [TelegramMediaPollOptionVoters]?
                        if isClosed {
                            voters = poll.results.voters ?? []
                        } else {
                            voters = poll.results.voters
                        }
                        var selectedOptionIds = Set<Data>()
                        var correctOptionIds = Set<Data>()
                        if let voters = voters {
                            for voter in voters {
                                if voter.selected {
                                    selectedOptionIds.insert(voter.opaqueIdentifier)
                                }
                                if voter.isCorrect {
                                    correctOptionIds.insert(voter.opaqueIdentifier)
                                }
                            }
                        }
                        let didVote = !selectedOptionIds.isEmpty
                        if let voters = voters, let totalVoters = poll.results.totalVoters {
                            totalVoterCount = totalVoters
                            if didVote || isClosed {
                                for i in 0 ..< poll.options.count {
                                    inner: for optionVoters in voters {
                                        if optionVoters.opaqueIdentifier == poll.options[i].opaqueIdentifier {
                                            optionVoterCount[i] = optionVoters.count
                                            maxOptionVoterCount = max(maxOptionVoterCount, optionVoters.count)
                                            break inner
                                        }
                                    }
                                }
                            }
                        }
                        
                        var optionVoterCounts: [Int]
                        if totalVoterCount != 0 {
                            optionVoterCounts = countNicePercent(votes: (0 ..< poll.options.count).map({ Int(optionVoterCount[$0] ?? 0) }), total: Int(totalVoterCount))
                        } else {
                            optionVoterCounts = Array(repeating: 0, count: poll.options.count)
                        }
                        
                        text = strings.VoiceOver_Chat_Title(poll.text).string
                        text.append(". ")
                        
                        text.append(strings.VoiceOver_Chat_PollOptionCount(Int32(poll.options.count)))
                        text.append(": ")
                        var optionsText = ""
                        for i in 0 ..< poll.options.count {
                            let option = poll.options[i]
                            
                            if !optionsText.isEmpty {
                                optionsText.append(", ")
                            }
                            optionsText.append(option.text)
                            if selectedOptionIds.contains(option.opaqueIdentifier) {
                                optionsText.append(", ")
                                optionsText.append(strings.VoiceOver_Chat_OptionSelected)
                            }
                            if case .quiz = poll.kind, (didVote || isClosed), correctOptionIds.contains(option.opaqueIdentifier) {
                                optionsText.append(isRu ? ", правильный ответ" : ", correct answer")
                            }
                            
                            if let _ = optionVoterCount[i] {
                                if maxOptionVoterCount != 0 && totalVoterCount != 0 {
                                    optionsText.append(", \(optionVoterCounts[i])%")
                                }
                            }
                        }
                        text.append("\(optionsText). ")
                        if totalVoterCount != 0 {
                            text.append(strings.VoiceOver_Chat_PollVotes(Int32(totalVoterCount)))
                        } else {
                            text.append(strings.VoiceOver_Chat_PollNoVotes)
                        }
                        if isClosed {
                            text.append(strings.VoiceOver_Chat_PollFinalResults)
                        } else if !didVote, item.message.id.namespace == Namespaces.Message.Cloud, poll.pollId.namespace == Namespaces.Media.CloudPoll {
                            text.append(isRu ? ". Чтобы проголосовать, смахните вниз" : ". Swipe down to vote")
                        }
                    }
                }
                
                var result = ""
                
                if let isSelected = isSelected {
                    if isSelected {
                        result += item.presentationData.strings.VoiceOver_Chat_Selected
                        result += "\n"
                    }
                    traits.insert(.startsMediaSession)
                }
                
                result += "\(text)"
                
                // Настройка OpenGram «У сегодняшних сообщений — только время»
                // (отзыв Лизы 2026-11-28): дата и год у сегодняшних лишние.
                let messageDate = Date(timeIntervalSince1970: Double(message.timestamp))
                let dateString: String
                if SGSimpleSettings.shared.voTodayTimeOnly && Calendar.current.isDateInToday(messageDate) {
                    dateString = DateFormatter.localizedString(from: messageDate, dateStyle: .none, timeStyle: .short)
                } else {
                    dateString = DateFormatter.localizedString(from: messageDate, dateStyle: .medium, timeStyle: .short)
                }
                
                result += "\n\(dateString)"
                if !isIncoming && !isReply {
                    result += "\n"
                    if item.sending {
                        result += item.presentationData.strings.VoiceOver_Chat_Sending
                    } else if item.failed {
                        result += item.presentationData.strings.VoiceOver_Chat_Failed
                    } else {
                        if item.read {
                            if announceIncomingAuthors {
                                result += item.presentationData.strings.VoiceOver_Chat_SeenByRecipients
                            } else {
                                result += item.presentationData.strings.VoiceOver_Chat_SeenByRecipient
                            }
                        }
                        for attribute in message.attributes {
                            if let attribute = attribute as? ConsumableContentMessageAttribute {
                                if !attribute.consumed {
                                    if announceIncomingAuthors {
                                        result += item.presentationData.strings.VoiceOver_Chat_NotPlayedByRecipients
                                    } else {
                                        result += item.presentationData.strings.VoiceOver_Chat_NotPlayedByRecipient
                                    }
                                } else {
                                    if announceIncomingAuthors {
                                        result += item.presentationData.strings.VoiceOver_Chat_PlayedByRecipients
                                    } else {
                                        result += item.presentationData.strings.VoiceOver_Chat_PlayedByRecipient
                                    }
                                }
                            }
                        }
                    }
                }
                value = result
            } else {
                value = ""
            }
            
            if label.isEmpty {
                if let author = message.author {
                    if isIncoming {
                        label = EnginePeer(author).displayTitle(strings: item.presentationData.strings, displayOrder: item.presentationData.nameDisplayOrder)
                    } else {
                        label = item.presentationData.strings.VoiceOver_Chat_YourMessage
                    }
                } else {
                    label = item.presentationData.strings.VoiceOver_Chat_Message
                }
            }
            
            return (label, value)
        }
        
        var (label, value) = dataForMessage(item.message, false)
        var replyValue: String?
        var replyAfterTextLabel: String?

        // VoiceOver: пост из нескольких файлов (музыка, документы) — бабл один,
        // а озвучка строилась только по первому файлу: не было ни количества,
        // ни остальных названий, ни подписи (она обычно у последнего файла)
        // — отзыв тестировщика 2026-10-16. Перечисляем все и читаем подписи.
        var groupMessages: [Message] = []
        for (contentMessage, _) in item.content {
            groupMessages.append(contentMessage)
        }
        var rotorAttachments: [(title: String, messageId: MessageId)] = []
        if groupMessages.count > 1 {
            // Озвучка — коротко: «2 вложения, музыка» и подписи. Сами файлы —
            // в роторе «Вложения» (свайп вверх/вниз, двойной тап — открыть /
            // проиграть). Решение тестировщиков 2026-10-17.
            let isRu = isRussianBaseLanguage(item: item)
            var kinds = Set<String>()
            for groupMessage in groupMessages {
                var kind = "file"
                var title: String?
                for media in groupMessage.media {
                    if let file = media as? TelegramMediaFile {
                        var audioTitle: String?
                        var isVoice = false
                        var isAudio = false
                        for attribute in file.attributes {
                            if case let .Audio(voice, _, trackTitle, performer, _) = attribute {
                                isAudio = true
                                isVoice = voice
                                let parts = [performer, trackTitle].compactMap { $0 }.filter { !$0.isEmpty }
                                if !parts.isEmpty {
                                    audioTitle = parts.joined(separator: " — ")
                                }
                            }
                        }
                        if isVoice {
                            kind = "voice"
                            title = isRu ? "Голосовое сообщение" : "Voice message"
                        } else if isAudio {
                            kind = "music"
                            title = audioTitle ?? file.fileName
                        } else if file.isVideo {
                            kind = "video"
                            title = file.fileName ?? (isRu ? "Видео" : "Video")
                        } else {
                            kind = "file"
                            title = file.fileName
                        }
                    } else if media is TelegramMediaImage {
                        kind = "photo"
                        title = isRu ? "Фото" : "Photo"
                    }
                }
                kinds.insert(kind)
                let fallback = isRu ? "Вложение" : "Attachment"
                rotorAttachments.append((title: "\(rotorAttachments.count + 1). \(title ?? fallback)", messageId: groupMessage.id))
            }
            let count = groupMessages.count
            let kindTitle: String
            if kinds.count == 1, let kind = kinds.first {
                switch kind {
                case "music":
                    kindTitle = isRu ? "музыка" : "music"
                case "voice":
                    kindTitle = isRu ? "голосовые сообщения" : "voice messages"
                case "video":
                    kindTitle = isRu ? "видео" : "videos"
                case "photo":
                    kindTitle = isRu ? "фото" : "photos"
                default:
                    kindTitle = isRu ? "файлы" : "files"
                }
            } else {
                kindTitle = isRu ? "разные" : "mixed"
            }
            var groupSummary = isRu ? "\(count) \(russianPluralAttachments(count)), \(kindTitle)" : "\(count) attachments, \(kindTitle)"
            for groupMessage in groupMessages where groupMessage.id != item.message.id && !groupMessage.text.isEmpty {
                groupSummary += "\n" + item.presentationData.strings.VoiceOver_Chat_Caption(groupMessage.text).string
            }
            value = value.isEmpty ? groupSummary : "\(groupSummary)\n\(value)"
        }

        // Ссылки из текста всех сообщений поста — для ротора «Ссылки».
        var rotorLinks: [(title: String, value: String?, url: String)] = []
        for linkMessage in (groupMessages.isEmpty ? [item.message] : groupMessages) {
            let text = linkMessage.text as NSString
            for attribute in linkMessage.attributes {
                guard let attribute = attribute as? TextEntitiesMessageAttribute else {
                    continue
                }
                for entity in attribute.entities {
                    let range = NSRange(location: entity.range.lowerBound, length: entity.range.count)
                    guard range.location >= 0, range.location + range.length <= text.length else {
                        continue
                    }
                    let substring = text.substring(with: range)
                    switch entity.type {
                    case .Url:
                        rotorLinks.append((title: substring, value: nil, url: substring))
                    case let .TextUrl(url):
                        rotorLinks.append((title: substring, value: URL(string: url)?.host ?? url, url: url))
                    case .Email:
                        rotorLinks.append((title: substring, value: nil, url: "mailto:\(substring)"))
                    case .Mention:
                        // VoiceOver: @username — тоже ссылка в роторе «Ссылки»
                        // (отзыв 2026-11: «на упоминание нельзя кликнуть»).
                        let username = substring.hasPrefix("@") ? String(substring.dropFirst()) : substring
                        if !username.isEmpty {
                            rotorLinks.append((title: substring, value: nil, url: "https://t.me/\(username)"))
                        }
                    case let .TextMention(peerId):
                        rotorLinks.append((title: substring, value: nil, url: "tg://user?id=\(peerId.id._internalGetInt64Value())"))
                    default:
                        break
                    }
                }
            }
        }
        
        for attribute in item.message.attributes {
            if let attribute = attribute as? TextEntitiesMessageAttribute {
                var hasUrls = false
                loop: for entity in attribute.entities {
                    switch entity.type {
                        case .Url:
                            if hasUrls {
                                singleUrl = nil
                                break loop
                            } else {
                                if let range = Range<String.Index>(NSRange(location: entity.range.lowerBound, length: entity.range.count), in: item.message.text) {
                                    singleUrl = String(item.message.text[range])
                                    hasUrls = true
                                }
                            }
                        case let .TextUrl(url):
                            if hasUrls {
                                singleUrl = nil
                                break loop
                            } else {
                                singleUrl = url
                                hasUrls = true
                            }
                        default:
                            break
                    }
                }
            } else if let attribute = attribute as? ReplyMessageAttribute, let replyMessage = item.message.associatedMessages[attribute.messageId] {
                var replyLabel: String
                // Короче, чем «Ответ на сообщение от:» (отзыв Кристины 2026-11-27).
                let replyIsRu = isRussianBaseLanguage(item: item)
                if replyMessage.flags.contains(.Incoming) {
                    if let author = replyMessage.author {
                        let authorTitle = EnginePeer(author).displayTitle(strings: item.presentationData.strings, displayOrder: item.presentationData.nameDisplayOrder)
                        replyLabel = replyIsRu ? "Ответ на: \(authorTitle)" : item.presentationData.strings.VoiceOver_Chat_ReplyFrom(authorTitle).string
                    } else {
                        replyLabel = replyIsRu ? "Ответ на сообщение" : item.presentationData.strings.VoiceOver_Chat_Reply
                    }
                } else {
                    replyLabel = replyIsRu ? "Ответ на ваше сообщение" : item.presentationData.strings.VoiceOver_Chat_ReplyToYourMessage
                }
                
                let (_, replyMessageValue) = dataForMessage(replyMessage, true)
                replyValue = replyMessageValue
                
                if SGSimpleSettings.shared.voReplyInfoAfterText {
                    // Настройка «Сведения об ответе — после текста»: имя и
                    // текст сначала, «Ответ на: имя: текст» — в конце.
                    replyAfterTextLabel = replyLabel
                } else {
                    label = "\(replyLabel) . \(label)"
                }
            }
        }
        
        if hint == nil && singleUrl != nil {
            hint = item.presentationData.strings.VoiceOver_Chat_OpenLinkHint
        }
        
        if let forwardInfo = item.message.forwardInfo {
            let forwardLabel: String
            if let author = forwardInfo.author, author.id == item.context.account.peerId {
                forwardLabel = item.presentationData.strings.VoiceOver_Chat_ForwardedFromYou
            } else {
                let peerString: String
                if let peer = forwardInfo.author {
                    if let authorName = forwardInfo.authorSignature {
                        peerString = "\(EnginePeer(peer).displayTitle(strings: item.presentationData.strings, displayOrder: item.presentationData.nameDisplayOrder)) (\(authorName))"
                    } else {
                        peerString = EnginePeer(peer).displayTitle(strings: item.presentationData.strings, displayOrder: item.presentationData.nameDisplayOrder)
                    }
                } else if let authorName = forwardInfo.authorSignature {
                    peerString = authorName
                } else {
                    peerString = ""
                }
                forwardLabel = item.presentationData.strings.VoiceOver_Chat_ForwardedFrom(peerString).string
            }
            label = "\(forwardLabel). \(label)"
        }
        
        // Реакции и просмотры — в конце озвучки сообщения, после даты и статуса
        // (просьба тестировщика 2026-10-15: раньше их было слышно только в
        // роторе действий).
        var voSummarySuffix: String?
        if isSelected == nil {
            var canReply = item.controllerInteraction.canSetupReply(item.message) == .reply
            for media in item.content.firstMessage.media {
                if let _ = media as? TelegramMediaExpiredContent {
                    canReply = false
                }
                else if let media = media as? TelegramMediaAction {
                    if case .phoneCall = media.action {
                    } else if case .conferenceCall = media.action {
                    } else {
                        canReply = false
                    }
                }
            }
            
            // canReply больше не используется в быстрых действиях (кнопку
            // «Ответить» из ротора убрали); оставляем вычисление как есть, но
            // глушим предупреждение «written but never read».
            _ = canReply

            // VoiceOver: быстрый доступ (ротор custom actions сообщения) сведён к
            // «Открыть меню». «Ответить»/«Комментарии»/«Реакции» как действия
            // убраны отсюда — они доступны внутри самого контекстного меню.
            //
            // Количество комментариев и переход в тред обеспечивает кнопка-футер
            // «Просмотреть N комментариев» под постом (отдельный VO-элемент,
            // см. ChatMessageCommentFooterContentNode). Поэтому в озвучку самого
            // сообщения счётчик НЕ добавляем — иначе дубль: «N комментариев» на
            // сообщении и на футере.

            // VoiceOver: цепочка свайпа вниз на сообщении — быстрые действия
            // («Ответить» … «Удалить»), затем каждая реакция со счётчиком,
            // затем количество просмотров (.info: активация — no-op, только
            // озвучка), в конце «Открыть меню». Свайпы влево/вправо в роторе
            // действий iOS всегда уводят на соседний элемент — перехватить их
            // нельзя, поэтому перебор сделан свайпами вниз/вверх.
            var voReactionEntries: [(name: String, count: Int32, value: MessageReaction.Reaction)] = []
            if let reactionsAttribute = item.message.reactionsAttribute {
                for reaction in reactionsAttribute.reactions {
                    let title: String
                    switch reaction.value {
                    case let .builtin(emoji):
                        title = emoji
                    case let .custom(fileId):
                        var alt: String?
                        if let file = item.message.associatedMedia[MediaId(namespace: Namespaces.Media.CloudFile, id: fileId)] as? TelegramMediaFile {
                            attributeLoop: for attribute in file.attributes {
                                if case let .CustomEmoji(_, _, altValue, _) = attribute {
                                    alt = altValue.isEmpty ? nil : altValue
                                    break attributeLoop
                                }
                            }
                        }
                        title = alt ?? (isRussianBaseLanguage(item: item) ? "Реакция" : "Reaction")
                    case .stars:
                        title = isRussianBaseLanguage(item: item) ? "Звёзды" : "Stars"
                    }
                    voReactionEntries.append((name: title, count: reaction.count, value: reaction.value))
                }
            }
            var voViewCount: Int?
            for attribute in item.message.attributes {
                if let attribute = attribute as? ViewCountMessageAttribute {
                    voViewCount = attribute.count
                    break
                }
            }
            // VoiceOver: основные действия контекстного меню («Ответить»,
            // «Скопировать», «Закрепить», «Переслать», «Выделить»,
            // «Удалить») — прямо в цепочке свайпа вниз, тем же способом, что
            // и реакции. Список и замыкания формирует чат-контроллер
            // (accessibilityMessageQuickActions), он же решает доступность
            // каждого действия по правам и состоянию чата.
            // VoiceOver: опрос — голосование действиями сообщения (варианты
            // внутри бабла под VoiceOver недостижимы: сообщение — один элемент).
            customActions.append(contentsOf: voPollAccessibilityActions(item: item))
            // VoiceOver: кто поставил реакции (в группах и личке) — в меню
            // это вкладка списка реакций, под VO её не найти (отзыв 2026-11).
            customActions.append(contentsOf: voReactionListAccessibilityActions(item: item))

            // VoiceOver: инлайн-кнопки бота — первыми в цепочке свайпа вниз
            // (ради них сообщение обычно и открывают). Фильтр — как у бабла.
            if !item.message.isRestricted(platform: "ios", contentSettings: item.context.currentContentSettings.with { $0 }) {
                let hasExtendedMedia = item.message.media.contains(where: { ($0 as? TelegramMediaInvoice)?.extendedMedia != nil })
                for attribute in item.message.attributes {
                    guard let attribute = attribute as? ReplyMarkupMessageAttribute, attribute.flags.contains(.inline) else {
                        continue
                    }
                    for row in attribute.rows {
                        for button in row.buttons {
                            if hasExtendedMedia, case .payment = button.action {
                                continue
                            }
                            let title = button.title.trimmingCharacters(in: .whitespacesAndNewlines)
                            if title.isEmpty {
                                continue
                            }
                            customActions.append(ChatMessageAccessibilityCustomAction(name: title, target: nil, selector: #selector(self.noop), action: .messageButton(button)))
                        }
                    }
                }
            }
            if let quickActions = item.controllerInteraction.accessibilityMessageQuickActions?(item.message) {
                for quickAction in quickActions {
                    customActions.append(ChatMessageAccessibilityCustomAction(name: quickAction.title, target: nil, selector: #selector(self.noop), action: .perform(quickAction.action)))
                }
            }

            do {
                let isRu = isRussianBaseLanguage(item: item)
                var summaryParts: [String] = []
                if !voReactionEntries.isEmpty {
                    let reactionList = voReactionEntries.map { "\($0.name) \($0.count)" }
                    summaryParts.append("\(isRu ? "Реакции" : "Reactions"): \(reactionList.joined(separator: ", "))")
                }
                if let voViewCount {
                    summaryParts.append(isRu ? "\(voViewCount) \(russianPluralViews(voViewCount))" : (voViewCount == 1 ? "1 view" : "\(voViewCount) views"))
                }
                if !summaryParts.isEmpty {
                    voSummarySuffix = summaryParts.joined(separator: ". ")
                }
            }

            if !voReactionEntries.isEmpty || voViewCount != nil {
                // Заголовок «Реакции и просмотры» убран по просьбе незрячих
                // пользователей — лишний информационный стоп в цепочке.
                let isRu = isRussianBaseLanguage(item: item)
                for entry in voReactionEntries {
                    // Двойной тап по пункту-реакции ставит/снимает её (обработка
                    // в performLocalAccessibilityCustomAction нод сообщений).
                    customActions.append(ChatMessageAccessibilityCustomAction(name: "\(entry.name): \(entry.count)", target: nil, selector: #selector(self.noop), action: .toggleReaction(entry.value)))
                }
                if let voViewCount {
                    let viewsTitle: String
                    if isRu {
                        viewsTitle = "\(voViewCount) \(russianPluralViews(voViewCount))"
                    } else {
                        viewsTitle = voViewCount == 1 ? "1 view" : "\(voViewCount) views"
                    }
                    customActions.append(ChatMessageAccessibilityCustomAction(name: viewsTitle, target: nil, selector: #selector(self.noop), action: .info))
                }
            }

            // VoiceOver: пункт «Реакции» перед «Открыть меню» — двойной тап
            // открывает панель выбора реакций с курсором сразу на первой
            // реакции (флаг accessibilityFocusReactionsOnNextPresent в
            // обработчиках .reactions); дальше свайпы влево/вправо ходят по
            // реакциям, двойной тап ставит выбранную. После выбора звучит
            // подтверждение и курсор возвращается на сообщение (см.
            // ChatControllerOpenMessageContextMenu).
            if canAddMessageReactions(message: item.message) {
                customActions.append(ChatMessageAccessibilityCustomAction(name: isRussianBaseLanguage(item: item) ? "Реакции" : "Reactions", target: nil, selector: #selector(self.noop), action: .reactions))
            }
            customActions.append(ChatMessageAccessibilityCustomAction(name: item.presentationData.strings.VoiceOver_MessageContextOpenMessageMenu, target: nil, selector: #selector(self.noop), action: .options))
        }
        
        if let replyAfterTextLabel {
            if let replyValue, !replyValue.isEmpty {
                value = "\(value). \(replyAfterTextLabel): \(replyValue)"
            } else {
                value = "\(value). \(replyAfterTextLabel)"
            }
        } else if let replyValue {
            value = "\(value). \(item.presentationData.strings.VoiceOver_Chat_ReplyingToMessage(replyValue).string)"
        }
        if let voSummarySuffix {
            value = value.isEmpty ? voSummarySuffix : "\(value)\n\(voSummarySuffix)"
        }
        
        self.label = label
        self.value = value
        self.hint = hint
        self.traits = traits
        self.customActions = customActions.isEmpty ? nil : customActions
        self.singleUrl = singleUrl
        self.rotorLinks = rotorLinks
        self.rotorAttachments = rotorAttachments
    }
    
    @objc private func noop() {
    }

    @objc fileprivate func voNoopSelector() {
    }
}

// VoiceOver: выбранные (ещё не отправленные) варианты опроса с несколькими
// ответами. Отметки бабла (радио-ноды) из действий сообщения недоступны,
// поэтому выбор копим здесь и отправляем действием «Голосовать».
private var voPollPendingSelections: [MessageId: [Data]] = [:]

private var voReactionListContexts: [MessageId: (EngineMessageReactionListContext, Disposable)] = [:]

private func voReactionListAccessibilityActions(item: ChatMessageItem) -> [ChatMessageAccessibilityCustomAction] {
    guard let reactionsAttribute = item.message.reactionsAttribute, !reactionsAttribute.reactions.isEmpty, canViewMessageReactionList(message: item.message) else {
        return []
    }
    let isRu = isRussianBaseLanguage(item: item)
    let context = item.context
    let message = item.message
    let strings = item.presentationData.strings
    let nameDisplayOrder = item.presentationData.nameDisplayOrder
    let noop = #selector(ChatMessageAccessibilityData.voNoopSelector)
    return [ChatMessageAccessibilityCustomAction(name: isRu ? "Кто отреагировал" : "Who reacted", target: nil, selector: noop, action: .perform({
        let messageId = message.id
        if let (_, disposable) = voReactionListContexts[messageId] {
            disposable.dispose()
        }
        UIAccessibility.post(notification: .announcement, argument: isRu ? "Загрузка…" : "Loading…")
        let listContext = context.engine.messages.messageReactionList(message: EngineMessage(message), readStats: nil, reaction: nil)
        let disposable = MetaDisposable()
        voReactionListContexts[messageId] = (listContext, disposable)
        disposable.set((listContext.state
        |> filter { state in
            return !state.items.isEmpty || !state.canLoadMore
        }
        |> take(1)
        |> deliverOnMainQueue).startStrict(next: { state in
            voReactionListContexts.removeValue(forKey: messageId)
            var parts: [String] = []
            for listItem in state.items.prefix(30) {
                let name = listItem.peer.displayTitle(strings: strings, displayOrder: nameDisplayOrder)
                var reactionTitle: String?
                switch listItem.reaction {
                case let .builtin(emoji):
                    reactionTitle = emoji
                case .custom:
                    reactionTitle = isRu ? "реакция" : "reaction"
                case .stars:
                    reactionTitle = isRu ? "звёзды" : "stars"
                case .none:
                    reactionTitle = nil
                }
                if let reactionTitle {
                    parts.append("\(name) — \(reactionTitle)")
                } else {
                    parts.append(name)
                }
            }
            let text: String
            if parts.isEmpty {
                text = isRu ? "Список реакций недоступен" : "Reaction list is unavailable"
            } else {
                var result = parts.joined(separator: ", ")
                if state.totalCount > parts.count {
                    result += isRu ? ". И ещё \(state.totalCount - parts.count)" : ". And \(state.totalCount - parts.count) more"
                }
                text = result
            }
            UIAccessibility.post(notification: .announcement, argument: NSAttributedString(string: text, attributes: [.accessibilitySpeechQueueAnnouncement: true]))
        }))
    }))]
}

private func voPollAccessibilityActions(item: ChatMessageItem) -> [ChatMessageAccessibilityCustomAction] {
    guard let poll = item.message.media.first(where: { $0 is TelegramMediaPoll }) as? TelegramMediaPoll else {
        return []
    }
    let isRu = isRussianBaseLanguage(item: item)
    let strings = item.presentationData.strings
    let messageId = item.message.id
    let controllerInteraction = item.controllerInteraction
    let isClosed = isPollEffectivelyClosed(message: item.message, poll: poll)
    let isCloud = (messageId.namespace == Namespaces.Message.Cloud || Namespaces.Message.allNonRegular.contains(messageId.namespace)) && poll.pollId.namespace == Namespaces.Media.CloudPoll
    let hasVoted = poll.results.voters?.contains(where: { $0.selected }) ?? false
    var result: [ChatMessageAccessibilityCustomAction] = []
    let noop = #selector(ChatMessageAccessibilityData.voNoopSelector)

    if isCloud, !isClosed, !hasVoted {
        if case .poll(multipleAnswers: true) = poll.kind {
            // Имена действий строятся вместе с данными сообщения и до его
            // обновления не меняются — состояние отметки только озвучиваем.
            for option in poll.options {
                let opaque = option.opaqueIdentifier
                result.append(ChatMessageAccessibilityCustomAction(name: option.text, target: nil, selector: noop, action: .perform({
                    var selection = voPollPendingSelections[messageId] ?? []
                    let nowChecked: Bool
                    if let index = selection.firstIndex(of: opaque) {
                        selection.remove(at: index)
                        nowChecked = false
                    } else {
                        selection.append(opaque)
                        nowChecked = true
                    }
                    voPollPendingSelections[messageId] = selection
                    let state = nowChecked ? (isRu ? "отмечено" : "selected") : (isRu ? "отметка снята" : "deselected")
                    UIAccessibility.post(notification: .announcement, argument: "\(option.text), \(state)")
                })))
            }
            result.append(ChatMessageAccessibilityCustomAction(name: strings.MessagePoll_SubmitVote, target: nil, selector: noop, action: .perform({
                let selection = voPollPendingSelections[messageId] ?? []
                if selection.isEmpty {
                    UIAccessibility.post(notification: .announcement, argument: isRu ? "Сначала отметьте варианты" : "Select options first")
                    return
                }
                voPollPendingSelections[messageId] = nil
                controllerInteraction.requestSelectMessagePollOptions(messageId, selection)
            })))
        } else {
            for option in poll.options {
                let opaque = option.opaqueIdentifier
                result.append(ChatMessageAccessibilityCustomAction(name: option.text, target: nil, selector: noop, action: .perform({
                    controllerInteraction.requestSelectMessagePollOptions(messageId, [opaque])
                })))
            }
        }
    }
    if isCloud, poll.publicity == .public, hasVoted || isClosed, (poll.results.totalVoters ?? 0) > 0 {
        let pollId = poll.pollId
        result.append(ChatMessageAccessibilityCustomAction(name: strings.MessagePoll_ViewResults, target: nil, selector: noop, action: .perform({
            controllerInteraction.requestOpenMessagePollResults(messageId, pollId)
        })))
    }
    return result
}

// Наши кастомные ключи VoiceOver есть только в en.lproj — у русской
// локализации их в словаре нет, поэтому fallback должен учитывать язык.
// Определяем русский по baseLanguageCode (например, "ru", "ru-RU").
private func isRussianBaseLanguage(item: ChatMessageItem) -> Bool {
    return item.presentationData.strings.baseLanguageCode.lowercased().hasPrefix("ru")
}

/// Русское склонение слова «просмотр» для VO-озвучки счётчика.
private func russianPluralAttachments(_ count: Int) -> String {
    let mod100 = count % 100
    if mod100 >= 11 && mod100 <= 14 {
        return "вложений"
    }
    switch count % 10 {
    case 1:
        return "вложение"
    case 2, 3, 4:
        return "вложения"
    default:
        return "вложений"
    }
}

private func russianPluralViews(_ count: Int) -> String {
    let mod100 = count % 100
    if mod100 >= 11 && mod100 <= 14 {
        return "просмотров"
    }
    switch count % 10 {
    case 1:
        return "просмотр"
    case 2, 3, 4:
        return "просмотра"
    default:
        return "просмотров"
    }
}

public enum InternalBubbleTapAction {
    public struct Action {
        public var action: () -> Void
        public var contextMenuOnLongPress: Bool
        
        public init(_ action: @escaping () -> Void, contextMenuOnLongPress: Bool = false) {
            self.action = action
            self.contextMenuOnLongPress = contextMenuOnLongPress
        }
    }
    
    public struct OpenContextMenu {
        public var tapMessage: Message
        public var selectAll: Bool
        public var subFrame: CGRect
        public var disableDefaultPressAnimation: Bool
        
        public init(tapMessage: Message, selectAll: Bool, subFrame: CGRect, disableDefaultPressAnimation: Bool = false) {
            self.tapMessage = tapMessage
            self.selectAll = selectAll
            self.subFrame = subFrame
            self.disableDefaultPressAnimation = disableDefaultPressAnimation
        }
    }
    
    case action(Action)
    case optionalAction(() -> Void)
    case openContextMenu(OpenContextMenu)
}

open class ChatMessageItemView: ListViewItemNode, ChatMessageItemNodeProtocol {
    public let layoutConstants = (ChatMessageItemLayoutConstants.compact, ChatMessageItemLayoutConstants.regular)
    
    open var item: ChatMessageItem?
    open var accessibilityData: ChatMessageAccessibilityData?
    open var safeInsets = UIEdgeInsets()
    
    open var awaitingAppliedReaction: (MessageReaction.Reaction?, () -> Void)?
    
    private var fetchEffectDisposable: Disposable?
    
    public var playedEffectAnimation: Bool = false
    public var effectAnimationNodes: [ChatMessageTransitionNode.DecorationItemNode] = []
    
    private var wasFilteredKeywordTested: Bool = false
    private var matchedFilterKeyword: String? = nil
    
    public required init(rotated: Bool) {
        super.init(layerBacked: false, dynamicBounce: true, rotated: rotated)
        if rotated {
            self.transform = CATransform3DMakeRotation(CGFloat.pi, 0.0, 0.0, 1.0)
        }
    }

    required public init?(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        self.fetchEffectDisposable?.dispose()
    }

    // VoiceOver: в base-engine-режиме VO-элементом сообщения является сам
    // узел (isAccessibilityElement = true, см. промоушен в
    // ChatHistoryListNodeImpl.customAccessibilityElements), и его дефолтный
    // accessibility-фрейм — ПОЛНЫЙ фрейм вьюшки. Сообщение, уехавшее под
    // навбар (или под панель ввода), накрывало их своим фреймом, и касание
    // кнопки «Назад» ставило курсор на сообщение. Обрезаем фрейм по цепочке
    // AccessibilityClippingContainer (HistoryNodeContainer отдаёт видимую
    // область ленты между навбаром и панелью ввода); полностью скрытое
    // сообщение получает .zero и для касаний невидимо.
    override open var accessibilityFrame: CGRect {
        get {
            guard self.isNodeLoaded, !self.isLayerBacked, self.view.window != nil else {
                return super.accessibilityFrame
            }
            let rawFrame = UIAccessibility.convertToScreenCoordinates(self.bounds, in: self.view)
            return clipAccessibilityFrameToContainers(rawFrame, for: self)
        }
        set {
        }
    }
    
    override open func reuse() {
        super.reuse()
        
        self.item = nil
        self.frame = CGRect()
        self.wasFilteredKeywordTested = false
        self.matchedFilterKeyword = nil
    }
    
    open func setupItem(_ item: ChatMessageItem, synchronousLoad: Bool) {
        self.item = item
        
        if !self.wasFilteredKeywordTested && !SGSimpleSettings.shared.messageFilterKeywords.isEmpty && SGSimpleSettings.shared.ephemeralStatus > 1 {
            let incomingMessage = item.message.effectivelyIncoming(item.context.account.peerId)
            if incomingMessage {
                if let matchedKeyword = SGSimpleSettings.shared.messageFilterKeywords.first(where: { item.message.text.contains($0) }) {
                     self.matchedFilterKeyword = matchedKeyword
                     self.alpha = item.presentationData.theme.theme.overallDarkAppearance ? 0.2 : 0.3
                }
            }
        }
        self.wasFilteredKeywordTested = true
    }
    
    open func updateAccessibilityData(_ accessibilityData: ChatMessageAccessibilityData) {
        self.accessibilityData = accessibilityData
    }
    
    override open func layoutForParams(_ params: ListViewItemLayoutParams, item: ListViewItem, previousItem: ListViewItem?, nextItem: ListViewItem?) {
        if let item = item as? ChatMessageItem {
            let doLayout = self.asyncLayout()
            let merged = item.mergedWithItems(top: previousItem, bottom: nextItem, isRotated: item.controllerInteraction.chatIsRotated)
            let (layout, apply) = doLayout(item, params, merged.top, merged.bottom, merged.dateAtBottom)
            self.contentSize = layout.contentSize
            self.insets = layout.insets
            apply(.None, ListViewItemApply(isOnScreen: false), false)
        }
    }
    
    open func cancelInsertionAnimations() {
    }
    
    override open func animateInsertion(_ currentTimestamp: Double, duration: Double, options: ListViewItemAnimationOptions) {
        if options.short {
            //self.layer.animateBoundsOriginYAdditive(from: -self.bounds.size.height, to: 0.0, duration: 0.4, timingFunction: kCAMediaTimingFunctionSpring)
        } else {
            self.transitionOffset = options.invertOffsetDirection ? self.bounds.size.height * 1.4 : -self.bounds.size.height * 1.6
            self.addTransitionOffsetAnimation(0.0, duration: duration, beginAt: currentTimestamp)
        }
    }
    
    open func asyncLayout() -> (_ item: ChatMessageItem, _ params: ListViewItemLayoutParams, _ mergedTop: ChatMessageMerge, _ mergedBottom: ChatMessageMerge, _ dateHeaderAtBottom: ChatMessageHeaderSpec) -> (ListViewItemNodeLayout, (ListViewItemUpdateAnimation, ListViewItemApply, Bool) -> Void) {
        return { _, _, _, _, _ in
            return (ListViewItemNodeLayout(contentSize: CGSize(width: 32.0, height: 32.0), insets: UIEdgeInsets()), { _, _, _ in
                
            })
        }
    }
    
    public func matchesMessage(id: MessageId) -> Bool {
        if let item = self.item {
            for (message, _) in item.content {
                if message.id == id {
                    return true
                }
            }
        }
        return false
    }
    
    public func messages() -> [Message] {
        guard let item = self.item else {
            return []
        }
        var messages: [Message] = []
        for (message, _) in item.content {
            messages.append(message)
        }
        return messages
    }
    
    open func transitionNode(id: MessageId, media: Media, adjustRect: Bool) -> (ASDisplayNode, CGRect, () -> (UIView?, UIView?))? {
        return nil
    }
    
    open func makeContentSnapshot() -> (UIImage, CGRect)? {
        return nil
    }
    
    open func getMessageContextSourceNode(stableId: UInt32?) -> ContextExtractedContentContainingNode? {
        return nil
    }
    
    open func updateHiddenMedia() {
    }
    
    open func updateSelectionState(animated: Bool) {
    }
    
    open func updateSearchTextHighlightState() {
    }
    
    open func updateHighlightedState(animated: Bool) {
        var isHighlightedInOverlay = false
        if let item = self.item, let contextHighlightedState = item.controllerInteraction.contextHighlightedState {
            switch item.content {
                case let .message(message, _, _, _, _):
                    if contextHighlightedState.messageStableId == message.stableId {
                        isHighlightedInOverlay = true
                    }
                case let .group(messages):
                    for (message, _, _, _, _) in messages {
                        if contextHighlightedState.messageStableId == message.stableId {
                            isHighlightedInOverlay = true
                            break
                        }
                    }
            }
        }
        self.isHighlightedInOverlay = isHighlightedInOverlay
    }
    
    open func updateAutomaticMediaDownloadSettings() {
    }
    
    open func updateStickerSettings(forceStopAnimations: Bool) {
    }
    
    open func playMediaWithSound() -> ((Double?) -> Void, Bool, Bool, Bool, ASDisplayNode?)? {
        return nil
    }
    
    override open func headers() -> [ListViewItemHeader]? {
        if let item = self.item {
            return item.headers
        } else {
            return nil
        }
    }
    
    public func performMessageButtonAction(button: ReplyMarkupButton, progress: Promise<Bool>?) {
        if let item = self.item {
            switch button.action {
                case .text:
                    item.controllerInteraction.sendMessage(button.title)
                case let .url(url):
                    var concealed = true
                    if url.hasPrefix("tg://") {
                        concealed = false
                    }
                item.controllerInteraction.openUrl(ChatControllerInteraction.OpenUrl(url: url, concealed: concealed, progress: progress))
                case .requestMap:
                    item.controllerInteraction.shareCurrentLocation()
                case .requestPhone:
                    item.controllerInteraction.shareAccountContact()
                case .openWebApp:
                    item.controllerInteraction.requestMessageActionCallback(item.message, nil, true, false, progress)
                case let .callback(requiresPassword, data):
                    item.controllerInteraction.requestMessageActionCallback(item.message, data, false, requiresPassword, progress)
                case let .switchInline(samePeer, query, peerTypes):
                    var botPeer: Peer?
                    
                    var found = false
                    for attribute in item.message.attributes {
                        if let attribute = attribute as? InlineBotMessageAttribute {
                            if let peerId = attribute.peerId {
                                botPeer = item.message.peers[peerId]
                                found = true
                            }
                        }
                    }
                    if !found {
                        botPeer = item.message.author
                    }
                    
                    var peerId: PeerId?
                    if samePeer {
                        peerId = item.message.id.peerId
                    }
                    if let botPeer = botPeer, let addressName = botPeer.addressName {
                        item.controllerInteraction.activateSwitchInline(peerId, "@\(addressName) \(query)", peerTypes)
                    }
                case .payment:
                    item.controllerInteraction.openCheckoutOrReceipt(item.message.id, nil)
                case let .urlAuth(url, buttonId):
                    item.controllerInteraction.requestMessageActionUrlAuth(url, .message(id: item.message.id, buttonId: buttonId))
                case .setupPoll:
                    break
                case let .openUserProfile(peerId):
                    let _ = (item.context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId))
                    |> deliverOnMainQueue).startStandalone(next: { peer in
                        if let peer = peer {
                            item.controllerInteraction.openPeer(peer, .info(nil), nil, .default)
                        }
                    })
                case let .openWebView(url, simple):
                    item.controllerInteraction.openWebView(button.title, url, simple, .generic)
                case .requestPeer:
                    break
                case let .copyText(payload):
                    item.controllerInteraction.copyText(payload)
            }
        }
    }
    
    open func presentMessageButtonContextMenu(button: ReplyMarkupButton) {
        if let item = self.item {
            switch button.action {
                case let .url(url):
                    item.controllerInteraction.longTap(.url(url), ChatControllerInteraction.LongTapParams(message: item.message))
                default:
                    break
            }
        }
    }
    
    open func openMessageContextMenu() {
    }
    
    open func makeProgress() -> Promise<Bool>? {
        return nil
    }
    
    open func targetReactionView(value: MessageReaction.Reaction) -> UIView? {
        return nil
    }
    
    open func targetForStoryTransition(id: StoryId) -> UIView? {
        return nil
    }
    
    open func getStatusNode() -> ASDisplayNode? {
        return nil
    }

    private var attachedAvatarNodeOffset: CGFloat = 0.0
    private var attachedAvatarNodeIsHidden: Bool = false
    
    private var attachedDateHeader: (hasDate: Bool, hasPeer: Bool) = (false, false)

    override open func attachedHeaderNodesUpdated() {
        if !self.attachedAvatarNodeOffset.isZero {
            self.updateAttachedAvatarNodeOffset(offset: self.attachedAvatarNodeOffset, transition: .immediate)
        } else {
            for headerNode in self.attachedHeaderNodes {
                if let headerNode = headerNode as? ChatMessageAvatarHeaderNode {
                    headerNode.updateSelectionState(animated: false)
                }
            }
        }
        
        for headerNode in self.attachedHeaderNodes {
            if let headerNode = headerNode as? ChatMessageAvatarHeaderNode {
                headerNode.updateAvatarIsHidden(isHidden: self.attachedAvatarNodeIsHidden, transition: .immediate)
            }
        }
        
        for headerNode in self.attachedHeaderNodes {
            if let headerNode = headerNode as? ChatMessageDateHeaderNode {
                headerNode.updateItem(hasDate: self.attachedDateHeader.hasDate, hasPeer: self.attachedDateHeader.hasPeer)
            }
        }
    }

    open func updateAttachedAvatarNodeOffset(offset: CGFloat, transition: ContainedViewLayoutTransition) {
        self.attachedAvatarNodeOffset = offset
        for headerNode in self.attachedHeaderNodes {
            if let headerNode = headerNode as? ChatMessageAvatarHeaderNode {
                transition.updateSublayerTransformOffset(layer: headerNode.layer, offset: CGPoint(x: offset, y: 0.0))
            }
        }
    }
    
    open func updateAttachedAvatarNodeIsHidden(isHidden: Bool, transition: ContainedViewLayoutTransition) {
        self.attachedAvatarNodeIsHidden = isHidden
        for headerNode in self.attachedHeaderNodes {
            if let headerNode = headerNode as? ChatMessageAvatarHeaderNode {
                headerNode.updateAvatarIsHidden(isHidden: self.attachedAvatarNodeIsHidden, transition: transition)
            }
        }
    }
    
    open func updateAttachedDateHeader(hasDate: Bool, hasPeer: Bool) {
        self.attachedDateHeader = (hasDate, hasPeer)
        for headerNode in self.attachedHeaderNodes {
            if let headerNode = headerNode as? ChatMessageDateHeaderNode {
                headerNode.updateItem(hasDate: hasDate, hasPeer: hasPeer)
            }
        }
    }
    
    open func unreadMessageRangeUpdated() {
    }
    
    open func contentFrame() -> CGRect {
        return self.bounds
    }
    
    open func navigationTopAnchorForScrolling() -> CGFloat {
        return self.contentFrame().minY
    }
    
    private func playEffectAnimation(effect: AvailableMessageEffects.MessageEffect, force: Bool) {
        guard let item = self.item else {
            return
        }
        if self.playedEffectAnimation && !force {
            return
        }
        self.playedEffectAnimation = true
        
        if let effectAnimation = effect.effectAnimation?._parse() {
            self.playEffectAnimation(resource: effectAnimation.resource)
            if self.fetchEffectDisposable == nil {
                self.fetchEffectDisposable = freeMediaFileResourceInteractiveFetched(account: item.context.account, userLocation: .other, fileReference: .standalone(media: effectAnimation), resource: effectAnimation.resource).startStrict()
            }
        } else {
            let effectSticker = effect.effectSticker._parse()
            if let effectFile = effectSticker.videoThumbnails.first {
                self.playEffectAnimation(resource: effectFile.resource)
                if self.fetchEffectDisposable == nil {
                    self.fetchEffectDisposable = freeMediaFileResourceInteractiveFetched(account: item.context.account, userLocation: .other, fileReference: .standalone(media: effectSticker), resource: effectFile.resource).startStrict()
                }
            }
        }
    }
    
    open func messageEffectTargetView() -> UIView? {
        return nil
    }
    
    private func playEffectAnimation(resource: MediaResource) {
        guard let item = self.item else {
            return
        }
        guard let transitionNode = item.controllerInteraction.getMessageTransitionNode() as? ChatMessageTransitionNode else {
            return
        }
        
        let source = AnimatedStickerResourceSource(account: item.context.account, resource: resource, fitzModifier: nil)
        
        let animationSize = CGSize(width: 380.0, height: 380.0)
        let animationNodeFrame: CGRect
        
        guard let messageEffectView = self.messageEffectTargetView() else {
            return
        }
        
        animationNodeFrame = animationSize.centered(around: messageEffectView.convert(messageEffectView.bounds, to: self.view).center)
        
        if self.effectAnimationNodes.count >= 2 {
            return
        }
        
        let incomingMessage = item.message.effectivelyIncoming(item.context.account.peerId)

        do {
            let pathPrefix = item.context.account.postbox.mediaBox.shortLivedResourceCachePathPrefix(resource.id)
            
            let additionalAnimationNode: AnimatedStickerNode
            var effectiveScale: CGFloat = 1.0
            #if targetEnvironment(simulator)
            additionalAnimationNode = DirectAnimatedStickerNode()
            effectiveScale = 1.4
            #else
            additionalAnimationNode = DirectAnimatedStickerNode()
            effectiveScale = 1.4
            /*if "".isEmpty {
                additionalAnimationNode = DirectAnimatedStickerNode()
                effectiveScale = 1.4
            } else {
                additionalAnimationNode = LottieMetalAnimatedStickerNode()
            }*/
            #endif
            additionalAnimationNode.updateLayout(size: animationSize)
            additionalAnimationNode.setup(source: source, width: Int(animationSize.width * effectiveScale), height: Int(animationSize.height * effectiveScale), playbackMode: .once, mode: .direct(cachePathPrefix: pathPrefix))
            var animationFrame: CGRect
            let offsetScale: CGFloat = 0.3
            animationFrame = animationNodeFrame.offsetBy(dx: incomingMessage ? animationNodeFrame.width * offsetScale : -animationNodeFrame.width * offsetScale, dy: -10.0)
            
            animationFrame = animationFrame.offsetBy(dx: 0.0, dy: self.insets.top)
            additionalAnimationNode.frame = animationFrame
            if incomingMessage {
                additionalAnimationNode.transform = CATransform3DMakeScale(-1.0, 1.0, 1.0)
            }

            let decorationNode = transitionNode.add(decorationView: additionalAnimationNode.view, itemNode: self, aboveEverything: true)
            additionalAnimationNode.completed = { [weak self, weak decorationNode, weak transitionNode] _ in
                guard let decorationNode = decorationNode else {
                    return
                }
                self?.effectAnimationNodes.removeAll(where: { $0 === decorationNode })
                transitionNode?.remove(decorationNode: decorationNode)
            }
            additionalAnimationNode.isPlayingChanged = { [weak self, weak decorationNode, weak transitionNode] isPlaying in
                if !isPlaying {
                    guard let decorationNode = decorationNode else {
                        return
                    }
                    self?.effectAnimationNodes.removeAll(where: { $0 === decorationNode })
                    transitionNode?.remove(decorationNode: decorationNode)
                }
            }

            self.effectAnimationNodes.append(decorationNode)

            additionalAnimationNode.visibility = true
        }
    }
    
    public func removeEffectAnimations() {
        for decorationNode in self.effectAnimationNodes {
            if let additionalAnimationNode = decorationNode.contentView.asyncdisplaykit_node as? AnimatedStickerNode {
                additionalAnimationNode.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.2, removeOnCompletion: false, completion: { [weak additionalAnimationNode] _ in
                    additionalAnimationNode?.visibility = false
                })
            }
        }
    }
    
    public func currentMessageEffect() -> AvailableMessageEffects.MessageEffect? {
        guard let item = self.item else {
            return nil
        }
        var messageEffect: AvailableMessageEffects.MessageEffect?
        for attribute in item.message.attributes {
            if let attribute = attribute as? EffectMessageAttribute {
                if let availableMessageEffects = item.associatedData.availableMessageEffects {
                    for effect in availableMessageEffects.messageEffects {
                        if effect.id == attribute.id {
                            messageEffect = effect
                            break
                        }
                    }
                }
                break
            }
        }
        return messageEffect
    }
    
    public func playMessageEffect(force: Bool) {
        if let messageEffect = self.currentMessageEffect() {
            self.playEffectAnimation(effect: messageEffect, force: force)
        }
    }
}
