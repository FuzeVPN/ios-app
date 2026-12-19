"""Locally authored copy for the five protocol choices, and removal of the texts of the screens they replace."""
from pathlib import Path
import json

ROOT = Path(__file__).resolve().parents[1]
# One text per line, in this order: what each choice is for and when to pick it.
KEYS = (
    'connection_protocolAutomaticHint',
    'connection_protocolWireGuardHint',
    'connection_protocolOpenVpnHint',
    'connection_protocolAmneziaWgHint',
    'connection_protocolStealthHint',
)
# The app releases the AmneziaWG profile itself and renews the OpenVPN certificate at the next connection:
# the manual removal, its lock notice and the certificate row are gone, and Automatic has a single description.
REMOVED = (
    'connection_protocolAutomaticDirectHint',
    'connection_amneziaLocationLocked',
    'connection_removeAmneziaTitle',
    'connection_removeAmneziaBody',
    'connection_removeOnlyAmneziaBody',
    'action_removeAmneziaProfile',
    'action_renew',
    'connection_certificate',
    'connection_certificateValidUntil',
    'connection_certificateExpired',
    'connection_certificateAutoRenewal',
)

TEXTS = {
'en': '''Recommended. FuzeVPN uses the fastest connection and only switches protocols if your network blocks that connection. There’s nothing for you to set up.
The fastest. Near-instant connections and high speeds with modern encryption: the right choice for everyday use, streaming and gaming.
The safe bet. A protocol proven over more than twenty years, audited multiple times and known for its reliability.
For networks that block WireGuard. Only choose it if you can’t connect otherwise.
As a last resort, for networks that block all VPNs. Slower than the other protocols: only use it if none of the others will connect.''',
'es': '''Recomendado. FuzeVPN usa la conexión más rápida y solo cambia de protocolo si tu red la bloquea. No tienes que configurar nada.
El más rápido. Conexión casi instantánea y altas velocidades, con cifrado moderno: la opción ideal para el día a día, el streaming y los juegos.
La apuesta segura. Un protocolo probado durante más de veinte años, auditado en varias ocasiones y reconocido por su fiabilidad.
Para redes que bloquean WireGuard. Elígelo solo si no consigues conectarte de otra forma.
Como último recurso, para redes que bloquean todas las VPN. Más lento que los demás protocolos: úsalo solo si ningún otro logra conectarse.''',
'pt': '''Recomendado. O FuzeVPN usa a conexão mais rápida e só troca de protocolo se a sua rede bloqueá-la. Você não precisa configurar nada.
O mais rápido. Conexão quase instantânea e altas velocidades, com criptografia moderna: a escolha certa para o dia a dia, streaming e jogos.
A aposta segura. Um protocolo testado há mais de vinte anos, auditado várias vezes e reconhecido pela confiabilidade.
Para redes que bloqueiam o WireGuard. Escolha apenas se a conexão falhar de outra forma.
Como último recurso, para redes que bloqueiam todas as VPNs. Mais lento que os outros protocolos: use apenas se nenhum outro conseguir conectar.''',
'de': '''Empfohlen. FuzeVPN nutzt die schnellste Verbindung und wechselt das Protokoll nur, wenn Ihr Netzwerk diese blockiert. Sie müssen nichts einstellen.
Am schnellsten. Nahezu sofortiger Verbindungsaufbau und hohe Geschwindigkeiten mit moderner Verschlüsselung: die richtige Wahl für den Alltag, für Streaming und Gaming.
Die sichere Wahl. Ein seit über zwanzig Jahren bewährtes Protokoll, mehrfach auditiert und für seine Zuverlässigkeit bekannt.
Für Netzwerke, die WireGuard blockieren. Wählen Sie es nur, wenn die Verbindung sonst fehlschlägt.
Als letzter Ausweg für Netzwerke, die alle VPNs blockieren. Langsamer als die anderen Protokolle: Verwenden Sie ihn nur, wenn sich mit keinem anderen eine Verbindung herstellen lässt.''',
'fr': '''Recommandé. FuzeVPN utilise la connexion la plus rapide et ne change de protocole que si votre réseau la bloque. Vous n’avez rien à régler.
Le plus rapide. Connexion quasi instantanée et débits élevés, avec un chiffrement moderne : le bon choix au quotidien, pour le streaming et les jeux.
La valeur sûre. Un protocole éprouvé depuis plus de vingt ans, audité à plusieurs reprises et reconnu pour sa fiabilité.
Pour les réseaux qui bloquent WireGuard. À choisir seulement si la connexion échoue autrement.
En dernier recours, pour les réseaux qui bloquent tous les VPN. Plus lent que les autres protocoles : à utiliser seulement si aucun autre ne se connecte.''',
'ar': '''موصى به. يستخدم FuzeVPN الاتصال الأسرع، ولا يغيّر البروتوكول إلا إذا حظرته شبكتك. لا تحتاج إلى ضبط أي شيء.
الأسرع. اتصال شبه فوري وسرعات عالية مع تشفير حديث: الخيار المناسب للاستخدام اليومي والبث والألعاب.
الخيار الموثوق. بروتوكول مُجرَّب منذ أكثر من عشرين عامًا، خضع للتدقيق عدة مرات ويُعرف بموثوقيته.
للشبكات التي تحظر WireGuard. لا تختره إلا إذا تعذّر الاتصال بطريقة أخرى.
كحلّ أخير، للشبكات التي تحظر جميع شبكات VPN. أبطأ من البروتوكولات الأخرى: لا تستخدمه إلا إذا تعذّر الاتصال بأي بروتوكول آخر.''',
'tr': '''Önerilen. FuzeVPN en hızlı bağlantıyı kullanır ve yalnızca ağınız bu bağlantıyı engellerse protokol değiştirir. Hiçbir ayar yapmanız gerekmez.
En hızlısı. Neredeyse anında bağlantı, yüksek hız ve modern şifreleme: günlük kullanım, yayın izleme ve oyun için doğru tercih.
Güvenilir tercih. Yirmi yılı aşkın süredir kendini kanıtlamış, birçok kez denetlenmiş ve güvenilirliğiyle tanınan bir protokol.
WireGuard’ı engelleyen ağlar için. Yalnızca başka türlü bağlantı kurulamıyorsa seçin.
Son çare olarak, tüm VPN’leri engelleyen ağlar için. Diğer protokollerden daha yavaştır: yalnızca başka hiçbir protokol bağlanamıyorsa kullanın.''',
'ja': '''推奨。FuzeVPN が最も高速な接続を使用し、お使いのネットワークでその接続がブロックされている場合にのみプロトコルを切り替えます。設定は不要です。
最速。ほぼ瞬時に接続でき、通信速度も高速です。最新の暗号化技術を採用しており、普段使いにも、ストリーミングやゲームにも最適です。
安心の定番。20年以上の実績を持ち、複数回の監査を経た、信頼性の高さで定評のあるプロトコルです。
WireGuard がブロックされるネットワーク向け。ほかの方法で接続できない場合にのみ選択してください。
すべての VPN がブロックされるネットワーク向けの最終手段。ほかのプロトコルより低速なため、ほかのどのプロトコルでも接続できない場合にのみ使用してください。''',
'id': '''Direkomendasikan. FuzeVPN menggunakan koneksi tercepat dan hanya beralih protokol jika jaringan Anda memblokirnya. Anda tidak perlu mengatur apa pun.
Tercepat. Koneksi hampir instan dan kecepatan tinggi dengan enkripsi modern: pilihan tepat untuk penggunaan sehari-hari, streaming, dan gaming.
Pilihan yang aman. Protokol yang telah teruji selama lebih dari dua puluh tahun, sudah diaudit berkali-kali, dan dikenal karena keandalannya.
Untuk jaringan yang memblokir WireGuard. Pilih hanya jika koneksi tidak bisa tersambung dengan cara lain.
Sebagai upaya terakhir, untuk jaringan yang memblokir semua VPN. Lebih lambat daripada protokol lainnya: gunakan hanya jika tidak ada protokol lain yang bisa tersambung.''',
'ru': '''Рекомендуется. FuzeVPN использует самое быстрое подключение и меняет протокол, только если ваша сеть его блокирует. Ничего настраивать не нужно.
Самый быстрый. Почти мгновенное подключение и высокая скорость при современном шифровании: оптимальный выбор на каждый день, для стриминга и игр.
Беспроигрышный вариант. Проверенный протокол с более чем двадцатилетней историей, неоднократно прошедший аудит и известный своей надёжностью.
Для сетей, которые блокируют WireGuard. Выбирайте его, только если иначе подключиться не удаётся.
На крайний случай — для сетей, которые блокируют все VPN. Медленнее других протоколов: используйте его, только если не подключается ни один другой.''',
'it': '''Consigliato. FuzeVPN usa la connessione più veloce e cambia protocollo solo se la tua rete la blocca. Non devi impostare nulla.
Il più veloce. Connessione quasi istantanea e velocità elevate, con crittografia moderna: la scelta giusta per l’uso quotidiano, lo streaming e il gaming.
La scelta sicura. Un protocollo collaudato da oltre vent’anni, sottoposto più volte ad audit e noto per la sua affidabilità.
Per le reti che bloccano WireGuard. Sceglilo solo se la connessione non riesce in altro modo.
Come ultima risorsa, per le reti che bloccano tutte le VPN. Più lento degli altri protocolli: usalo solo se nessun altro riesce a connettersi.''',
'ko': '''권장. FuzeVPN이 가장 빠른 연결을 사용하며, 사용 중인 네트워크에서 이 연결을 차단하는 경우에만 프로토콜을 변경합니다. 따로 설정할 필요가 없습니다.
가장 빠름. 거의 즉각적인 연결과 빠른 전송 속도에 최신 암호화까지 갖춰 일상적인 사용은 물론 스트리밍과 게임에도 적합합니다.
믿을 수 있는 선택. 20년 넘게 검증된 프로토콜로, 여러 차례 보안 감사를 거쳤으며 신뢰성을 인정받고 있습니다.
WireGuard를 차단하는 네트워크용. 다른 방법으로 연결되지 않을 때만 선택하세요.
모든 VPN을 차단하는 네트워크를 위한 최후의 수단. 다른 프로토콜보다 느리므로 어떤 프로토콜로도 연결되지 않을 때만 사용하세요.''',
'pl': '''Zalecane. FuzeVPN korzysta z najszybszego połączenia i zmienia protokół tylko wtedy, gdy Twoja sieć je blokuje. Nie musisz niczego ustawiać.
Najszybszy. Niemal natychmiastowe połączenie i wysokie prędkości, a do tego nowoczesne szyfrowanie: właściwy wybór na co dzień, do streamingu i gier.
Pewny wybór. Protokół sprawdzony od ponad dwudziestu lat, wielokrotnie audytowany i ceniony za niezawodność.
Dla sieci, które blokują WireGuard. Wybierz go tylko wtedy, gdy w inny sposób nie udaje się połączyć.
W ostateczności, dla sieci, które blokują wszystkie VPN-y. Wolniejszy od pozostałych protokołów: używaj go tylko wtedy, gdy z żadnym innym nie da się połączyć.''',
'nl': '''Aanbevolen. FuzeVPN gebruikt de snelste verbinding en wisselt alleen van protocol als je netwerk die blokkeert. Je hoeft niets in te stellen.
De snelste. Vrijwel directe verbinding en hoge snelheden, met moderne versleuteling: de juiste keuze voor dagelijks gebruik, streaming en gaming.
De vertrouwde keuze. Een protocol dat zich al meer dan twintig jaar heeft bewezen, meerdere keren is geaudit en bekendstaat om zijn betrouwbaarheid.
Voor netwerken die WireGuard blokkeren. Kies dit protocol alleen als de verbinding anders mislukt.
Als laatste redmiddel, voor netwerken die alle VPN’s blokkeren. Trager dan de andere protocollen: gebruik dit alleen als geen enkel ander protocol verbinding maakt.''',
'hi': '''अनुशंसित। FuzeVPN सबसे तेज़ कनेक्शन का इस्तेमाल करता है और प्रोटोकॉल सिर्फ़ तभी बदलता है जब आपका नेटवर्क उसे ब्लॉक करे। आपको कुछ भी सेट करने की ज़रूरत नहीं है।
सबसे तेज़। लगभग तुरंत कनेक्शन और तेज़ स्पीड, आधुनिक एन्क्रिप्शन के साथ: रोज़मर्रा के इस्तेमाल, स्ट्रीमिंग और गेमिंग के लिए सही विकल्प।
भरोसेमंद विकल्प। बीस से ज़्यादा सालों से आज़माया हुआ प्रोटोकॉल, जिसका कई बार ऑडिट हो चुका है और जो अपनी विश्वसनीयता के लिए जाना जाता है।
उन नेटवर्क के लिए जो WireGuard को ब्लॉक करते हैं। इसे सिर्फ़ तभी चुनें जब कनेक्शन किसी और तरीके से न हो पाए।
आख़िरी उपाय के तौर पर, उन नेटवर्क के लिए जो सभी VPN को ब्लॉक करते हैं। बाकी प्रोटोकॉल से धीमा: इसका इस्तेमाल सिर्फ़ तभी करें जब कोई और प्रोटोकॉल कनेक्ट न हो।''',
'vi': '''Khuyên dùng. FuzeVPN sử dụng kết nối nhanh nhất và chỉ đổi giao thức khi mạng của bạn chặn kết nối đó. Bạn không cần thiết lập gì cả.
Nhanh nhất. Kết nối gần như tức thì, tốc độ cao cùng mã hóa hiện đại: lựa chọn phù hợp cho nhu cầu hằng ngày, xem trực tuyến và chơi game.
Lựa chọn an toàn. Giao thức đã được kiểm chứng qua hơn hai mươi năm, nhiều lần được kiểm định bảo mật và được đánh giá cao về độ tin cậy.
Dành cho mạng chặn WireGuard. Chỉ chọn khi không thể kết nối bằng cách khác.
Phương án cuối cùng, dành cho mạng chặn mọi VPN. Chậm hơn các giao thức khác: chỉ dùng khi không có giao thức nào khác kết nối được.''',
'uk': '''Рекомендовано. FuzeVPN використовує найшвидше з’єднання і змінює протокол, лише якщо ваша мережа блокує це з’єднання. Вам нічого не потрібно налаштовувати.
Найшвидший. Майже миттєве з’єднання, висока швидкість і сучасне шифрування: вдалий вибір для щоденного використання, стримінгу та ігор.
Надійна класика. Протокол, перевірений понад двадцятьма роками використання, який неодноразово проходив аудит і відомий своєю надійністю.
Для мереж, які блокують WireGuard. Обирайте його, лише якщо інакше з’єднатися не вдається.
В крайньому разі — для мереж, які блокують усі VPN. Повільніший за інші протоколи: використовуйте його, лише якщо жоден інший не підключається.''',
'th': '''แนะนำ FuzeVPN จะใช้การเชื่อมต่อที่เร็วที่สุด และจะเปลี่ยนโปรโตคอลก็ต่อเมื่อเครือข่ายของคุณบล็อกการเชื่อมต่อนั้นเท่านั้น คุณไม่ต้องตั้งค่าใดๆ เลย
เร็วที่สุด เชื่อมต่อได้แทบทันทีและรับส่งข้อมูลได้เร็ว พร้อมการเข้ารหัสที่ทันสมัย เป็นตัวเลือกที่เหมาะสำหรับการใช้งานทุกวัน การสตรีม และการเล่นเกม
ตัวเลือกที่วางใจได้ โปรโตคอลที่ผ่านการพิสูจน์มานานกว่ายี่สิบปี ผ่านการตรวจสอบหลายครั้ง และขึ้นชื่อเรื่องความน่าเชื่อถือ
สำหรับเครือข่ายที่บล็อก WireGuard เลือกใช้เฉพาะเมื่อเชื่อมต่อด้วยวิธีอื่นไม่สำเร็จ
ใช้เป็นทางเลือกสุดท้าย สำหรับเครือข่ายที่บล็อก VPN ทั้งหมด ช้ากว่าโปรโตคอลอื่น ใช้เฉพาะเมื่อไม่มีโปรโตคอลอื่นเชื่อมต่อได้''',
'zh-Hans': '''推荐。FuzeVPN 会使用最快的连接，仅在您的网络屏蔽该连接时才切换协议。您无需进行任何设置。
速度最快。连接几乎瞬间完成，传输速率高，并采用现代加密技术：日常使用、观看流媒体和玩游戏的理想之选。
稳妥之选。历经二十多年考验的协议，曾多次接受审计，以可靠性著称。
适用于屏蔽 WireGuard 的网络。仅在其他方式均无法连接时选用。
作为最后手段，适用于屏蔽所有 VPN 的网络。速度比其他协议慢，仅在其他协议均无法连接时使用。''',
'zh-Hant': '''建議使用。FuzeVPN 會使用最快的連線，只有在您的網路封鎖該連線時才會切換協定。您無須進行任何設定。
速度最快。連線幾乎瞬間完成，傳輸速率高，並採用現代加密技術：日常使用、觀看串流和玩遊戲的理想選擇。
穩妥之選。歷經二十多年考驗的協定，曾多次接受稽核，可靠性備受肯定。
適用於封鎖 WireGuard 的網路。僅在其他方式皆無法連線時選用。
作為最後手段，適用於封鎖所有 VPN 的網路。速度比其他協定慢，僅在其他協定皆無法連線時使用。''',
'fa': '''پیشنهادی. FuzeVPN از سریع‌ترین اتصال استفاده می‌کند و فقط وقتی شبکهٔ شما آن را مسدود کند، پروتکل را تغییر می‌دهد. نیازی به تنظیم چیزی ندارید.
سریع‌ترین. اتصال تقریباً فوری و سرعت بالا، همراه با رمزگذاری مدرن: انتخابی مناسب برای استفادهٔ روزمره، استریم و بازی.
انتخاب مطمئن. پروتکلی که بیش از بیست سال آزموده شده، بارها ممیزی شده و به قابلیت اطمینان شهرت دارد.
برای شبکه‌هایی که WireGuard را مسدود می‌کنند. فقط وقتی آن را انتخاب کنید که اتصال به روش دیگری برقرار نشود.
به‌عنوان آخرین راه‌حل، برای شبکه‌هایی که همهٔ VPNها را مسدود می‌کنند. کندتر از پروتکل‌های دیگر است: فقط وقتی از آن استفاده کنید که هیچ پروتکل دیگری وصل نشود.''',
'ur': '''تجویز کردہ۔ FuzeVPN تیز ترین کنکشن استعمال کرتا ہے اور پروٹوکول صرف تب تبدیل کرتا ہے جب آپ کا نیٹ ورک اس کنکشن کو بلاک کرے۔ آپ کو کچھ بھی سیٹ اپ کرنے کی ضرورت نہیں۔
سب سے تیز۔ تقریباً فوری کنکشن اور تیز رفتار، جدید انکرپشن کے ساتھ: روزمرہ استعمال، اسٹریمنگ اور گیمنگ کے لیے بہترین انتخاب۔
قابلِ اعتماد انتخاب۔ بیس سال سے زیادہ عرصے سے آزمودہ پروٹوکول، جس کا کئی بار آڈٹ ہو چکا ہے اور جو اپنی بھروسے مندی کے لیے مشہور ہے۔
ان نیٹ ورکس کے لیے جو WireGuard کو بلاک کرتے ہیں۔ اسے صرف تب منتخب کریں جب کنکشن کسی اور طریقے سے نہ ہو سکے۔
آخری حربے کے طور پر، ان نیٹ ورکس کے لیے جو تمام VPN کو بلاک کرتے ہیں۔ یہ دوسرے پروٹوکولز سے سست ہے: اسے صرف تب استعمال کریں جب کوئی اور پروٹوکول کنیکٹ نہ ہو۔''',
'fil': '''Inirerekomenda. Ginagamit ng FuzeVPN ang pinakamabilis na koneksyon at nagpapalit lang ito ng protocol kapag hinaharangan ito ng iyong network. Wala kang kailangang ayusin.
Pinakamabilis. Halos instant na koneksyon at mataas na speed, na may modernong encryption: ang tamang pagpipilian sa araw-araw, para sa streaming at gaming.
Ang siguradong pagpipilian. Isang protocol na subok na nang mahigit dalawampung taon, ilang beses nang na-audit, at kilala sa pagiging maaasahan.
Para sa mga network na humaharang sa WireGuard. Piliin lang ito kung hindi ka makakonekta sa ibang paraan.
Bilang huling paraan, para sa mga network na humaharang sa lahat ng VPN. Mas mabagal kaysa sa ibang protocol: gamitin lang ito kung walang ibang protocol na makakonekta.''',
'ms': '''Disyorkan. FuzeVPN menggunakan sambungan terpantas dan hanya menukar protokol jika rangkaian anda menyekatnya. Anda tidak perlu menetapkan apa-apa.
Paling pantas. Sambungan hampir serta-merta dan kelajuan tinggi, dengan penyulitan moden: pilihan tepat untuk kegunaan harian, penstriman dan permainan.
Pilihan yang selamat. Protokol yang telah terbukti selama lebih daripada dua puluh tahun, diaudit beberapa kali dan terkenal kerana kebolehpercayaannya.
Untuk rangkaian yang menyekat WireGuard. Pilih protokol ini hanya jika sambungan gagal dengan pilihan lain.
Sebagai pilihan terakhir, untuk rangkaian yang menyekat semua VPN. Lebih perlahan daripada protokol lain: gunakan hanya jika tiada protokol lain yang berjaya bersambung.''',
'ro': '''Recomandat. FuzeVPN folosește cea mai rapidă conexiune și schimbă protocolul doar dacă rețeaua dumneavoastră o blochează. Nu trebuie să configurați nimic.
Cel mai rapid. Conectare aproape instantanee și viteze mari, cu criptare modernă: alegerea potrivită pentru fiecare zi, pentru streaming și jocuri.
Varianta sigură. Un protocol verificat de peste douăzeci de ani, auditat în repetate rânduri și recunoscut pentru fiabilitatea sa.
Pentru rețelele care blochează WireGuard. Alegeți-l doar dacă altfel conexiunea nu reușește.
Ca ultimă soluție, pentru rețelele care blochează toate VPN-urile. Mai lent decât celelalte protocoale: folosiți-l doar dacă niciun altul nu se conectează.''',
'cs': '''Doporučeno. FuzeVPN použije nejrychlejší připojení a protokol změní, jen pokud vaše síť toto připojení blokuje. Nemusíte nic nastavovat.
Nejrychlejší. Téměř okamžité připojení a vysoké rychlosti s moderním šifrováním: správná volba pro každodenní použití, streamování i hraní her.
Jistá volba. Protokol, který se osvědčuje už přes dvacet let, opakovaně prošel auditem a je známý svou spolehlivostí.
Pro sítě, které blokují WireGuard. Zvolte jej, jen pokud se jinak nepodaří připojit.
Jako poslední možnost pro sítě, které blokují všechny VPN. Pomalejší než ostatní protokoly: použijte jej, jen pokud se nepřipojí žádný jiný.''',
'sv': '''Rekommenderas. FuzeVPN använder den snabbaste anslutningen och byter bara protokoll om ditt nätverk blockerar den. Du behöver inte ställa in något.
Snabbast. Nästan omedelbar anslutning och höga hastigheter med modern kryptering: rätt val till vardags, för streaming och spel.
Det säkra kortet. Ett beprövat protokoll med över tjugo år på nacken, granskat flera gånger och känt för sin tillförlitlighet.
För nätverk som blockerar WireGuard. Välj det bara om anslutningen annars misslyckas.
Som sista utväg, för nätverk som blockerar alla VPN. Långsammare än de andra protokollen: använd det bara om inget annat protokoll lyckas ansluta.''',
'da': '''Anbefalet. FuzeVPN bruger den hurtigste forbindelse og skifter kun protokol, hvis dit netværk blokerer den. Du behøver ikke at indstille noget.
Den hurtigste. Næsten øjeblikkelig forbindelse og høje hastigheder med moderne kryptering: det rigtige valg i hverdagen, til streaming og gaming.
Det sikre valg. En protokol, der har bevist sit værd i over tyve år, er blevet auditeret flere gange og er kendt for sin pålidelighed.
Til netværk, der blokerer WireGuard. Vælg den kun, hvis forbindelsen ellers mislykkes.
Som sidste udvej til netværk, der blokerer alle VPN’er. Langsommere end de andre protokoller: brug den kun, hvis ingen af de andre kan oprette forbindelse.''',
'nb': '''Anbefalt. FuzeVPN bruker den raskeste tilkoblingen og bytter bare protokoll hvis nettverket ditt blokkerer den. Du trenger ikke å stille inn noe.
Raskest. Nesten umiddelbar tilkobling og høye hastigheter med moderne kryptering: det rette valget til hverdagsbruk, strømming og spilling.
Det trygge valget. En velprøvd protokoll med over tjue år på baken, revidert flere ganger og kjent for å være pålitelig.
For nettverk som blokkerer WireGuard. Velg denne bare hvis tilkoblingen ellers mislykkes.
Som en siste utvei, for nettverk som blokkerer alle VPN-er. Tregere enn de andre protokollene: bruk den bare hvis ingen av de andre klarer å koble til.''',
'el': '''Συνιστάται. Το FuzeVPN χρησιμοποιεί την ταχύτερη σύνδεση και αλλάζει πρωτόκολλο μόνο αν το δίκτυό σας την μπλοκάρει. Δεν χρειάζεται να ρυθμίσετε τίποτα.
Το ταχύτερο. Σχεδόν άμεση σύνδεση και υψηλές ταχύτητες, με σύγχρονη κρυπτογράφηση: η σωστή επιλογή για καθημερινή χρήση, streaming και gaming.
Η σίγουρη επιλογή. Ένα πρωτόκολλο δοκιμασμένο εδώ και πάνω από είκοσι χρόνια, που έχει ελεγχθεί επανειλημμένα και είναι γνωστό για την αξιοπιστία του.
Για δίκτυα που μπλοκάρουν το WireGuard. Επιλέξτε το μόνο αν δεν μπορείτε να συνδεθείτε αλλιώς.
Ως έσχατη λύση, για δίκτυα που μπλοκάρουν όλα τα VPN. Πιο αργή από τα άλλα πρωτόκολλα: χρησιμοποιήστε τη μόνο αν δεν συνδέεται κανένα άλλο.''',
'bn': '''প্রস্তাবিত। FuzeVPN দ্রুততম সংযোগ ব্যবহার করে এবং শুধু আপনার নেটওয়ার্ক সেটি ব্লক করলেই প্রোটোকল পরিবর্তন করে। আপনাকে কিছুই সেট করতে হবে না।
সবচেয়ে দ্রুত। আধুনিক এনক্রিপশনসহ প্রায় তাৎক্ষণিক সংযোগ ও উচ্চ গতি: প্রতিদিনের ব্যবহার, স্ট্রিমিং ও গেমিংয়ের জন্য সঠিক পছন্দ।
নির্ভরযোগ্য পছন্দ। বিশ বছরেরও বেশি সময় ধরে পরীক্ষিত একটি প্রোটোকল, একাধিকবার অডিট করা এবং নির্ভরযোগ্যতার জন্য সুপরিচিত।
যেসব নেটওয়ার্ক WireGuard ব্লক করে সেগুলোর জন্য। অন্যভাবে সংযোগ ব্যর্থ হলে তবেই এটি বেছে নিন।
শেষ উপায় হিসেবে, যেসব নেটওয়ার্ক সব VPN ব্লক করে সেগুলোর জন্য। অন্যান্য প্রোটোকলের চেয়ে ধীর: অন্য কোনো প্রোটোকল সংযুক্ত না হলে তবেই এটি ব্যবহার করুন।''',
'sw': '''Inapendekezwa. FuzeVPN hutumia muunganisho wenye kasi zaidi na hubadilisha itifaki tu ikiwa mtandao wako unauzuia. Huna haja ya kurekebisha chochote.
Yenye kasi zaidi. Muunganisho wa karibu papo hapo na kasi kubwa ya data, pamoja na usimbaji fiche wa kisasa: chaguo bora kwa matumizi ya kila siku, utiririshaji na michezo.
Chaguo la kuaminika. Itifaki iliyojaribiwa kwa zaidi ya miaka ishirini, iliyokaguliwa mara kadhaa na inayojulikana kwa kutegemewa kwake.
Kwa mitandao inayozuia WireGuard. Ichague tu ikiwa muunganisho utashindikana kwa njia nyingine.
Kama suluhisho la mwisho, kwa mitandao inayozuia VPN zote. Ni polepole kuliko itifaki nyingine: itumie tu ikiwa hakuna nyingine inayoweza kuunganisha.''',
'my': '''အကြံပြုထားသည်။ FuzeVPN သည် အမြန်ဆုံး ချိတ်ဆက်မှုကို အသုံးပြုပြီး သင့်ကွန်ရက်က ၎င်းကို ပိတ်ဆို့မှသာ ပရိုတိုကောကို ပြောင်းပါသည်။ သင် ဘာမျှ ချိန်ညှိရန် မလိုပါ။
အမြန်ဆုံး။ ချက်ချင်းနီးပါး ချိတ်ဆက်နိုင်ပြီး မြန်နှုန်းမြင့်မားကာ ခေတ်မီ ကုဒ်ဝှက်စနစ် ပါဝင်သဖြင့် နေ့စဉ်အသုံးပြုမှု၊ streaming နှင့် ဂိမ်းကစားခြင်းအတွက် သင့်တော်သော ရွေးချယ်မှု ဖြစ်ပါသည်။
စိတ်ချရသော ရွေးချယ်မှု။ နှစ်ပေါင်း နှစ်ဆယ်ကျော်ကြာ စမ်းသပ်အတည်ပြုပြီးဖြစ်သော ပရိုတိုကောဖြစ်ပြီး အကြိမ်ကြိမ် စစ်ဆေးအတည်ပြုခံထားရကာ ယုံကြည်စိတ်ချရမှုအတွက် လူသိများပါသည်။
WireGuard ကို ပိတ်ဆို့သော ကွန်ရက်များအတွက်။ အခြားနည်းဖြင့် ချိတ်ဆက်၍ မရမှသာ ရွေးချယ်ပါ။
နောက်ဆုံးနည်းလမ်းအဖြစ်၊ VPN အားလုံးကို ပိတ်ဆို့သော ကွန်ရက်များအတွက်။ အခြားပရိုတိုကောများထက် နှေးပါသည်။ အခြားမည်သည့် ပရိုတိုကောဖြင့်မျှ ချိတ်ဆက်၍ မရမှသာ အသုံးပြုပါ။''',
'km': '''ណែនាំ។ FuzeVPN ប្រើការតភ្ជាប់ដែលលឿនបំផុត ហើយប្ដូរប្រូតូកូលតែនៅពេលបណ្ដាញរបស់អ្នករារាំងការតភ្ជាប់នោះប៉ុណ្ណោះ។ អ្នកមិនចាំបាច់កំណត់អ្វីទេ។
លឿនបំផុត។ ការតភ្ជាប់ស្ទើរតែភ្លាមៗ និងល្បឿនខ្ពស់ ជាមួយការអ៊ិនគ្រីបទំនើប៖ ជម្រើសដ៏ល្អសម្រាប់ការប្រើប្រាស់ប្រចាំថ្ងៃ ការស្ទ្រីម និងការលេងហ្គេម។
ជម្រើសដែលទុកចិត្តបាន។ ប្រូតូកូលដែលត្រូវបានសាកល្បងអស់រយៈពេលជាងម្ភៃឆ្នាំ ធ្លាប់ឆ្លងកាត់សវនកម្មជាច្រើនដង និងល្បីថាមានភាពជឿជាក់ខ្ពស់។
សម្រាប់បណ្ដាញដែលរារាំង WireGuard។ ជ្រើសរើសវាតែនៅពេលដែលមិនអាចតភ្ជាប់តាមវិធីផ្សេងបានប៉ុណ្ណោះ។
ជាជម្រើសចុងក្រោយ សម្រាប់បណ្ដាញដែលរារាំង VPN ទាំងអស់។ យឺតជាងប្រូតូកូលផ្សេងទៀត៖ ប្រើវាតែនៅពេលដែលគ្មានប្រូតូកូលផ្សេងណាមួយអាចតភ្ជាប់បានប៉ុណ្ណោះ។''',
'uz': '''Tavsiya etiladi. FuzeVPN eng tezkor ulanishdan foydalanadi va protokolni faqat tarmog‘ingiz bu ulanishni bloklasa almashtiradi. Hech narsani sozlashingiz shart emas.
Eng tezkor. Deyarli bir zumda ulanish va yuqori tezlik, zamonaviy shifrlash bilan: kundalik foydalanish, striming va o‘yinlar uchun maqbul tanlov.
Ishonchli tanlov. Yigirma yildan ortiq vaqt davomida sinovdan o‘tgan, bir necha bor audit qilingan va puxtaligi bilan tanilgan protokol.
WireGuard’ni bloklaydigan tarmoqlar uchun. Faqat boshqa usulda ulanib bo‘lmasa tanlang.
Oxirgi chora sifatida, barcha VPN’larni bloklaydigan tarmoqlar uchun. Boshqa protokollarga qaraganda sekinroq: faqat boshqa hech qaysi protokol ulanmasa, undan foydalaning.''',
'ne': '''सिफारिस गरिएको। FuzeVPN ले सबैभन्दा छिटो जडान प्रयोग गर्छ र तपाईंको नेटवर्कले त्यसलाई रोकेमा मात्र प्रोटोकल बदल्छ। तपाईंले केही पनि मिलाउनुपर्दैन।
सबैभन्दा छिटो। लगभग तुरुन्तै जडान र उच्च गति, आधुनिक इन्क्रिप्सनसहित: दैनिक प्रयोग, स्ट्रिमिङ र गेमिङका लागि सही विकल्प।
भरपर्दो विकल्प। बीस वर्षभन्दा बढी समयदेखि परीक्षित प्रोटोकल, धेरै पटक अडिट गरिएको र विश्वसनीयताका लागि परिचित।
WireGuard रोक्ने नेटवर्कहरूका लागि। अन्य तरिकाले जडान असफल भएमा मात्र छान्नुहोस्।
अन्तिम उपायका रूपमा, सबै VPN रोक्ने नेटवर्कहरूका लागि। अन्य प्रोटोकलहरूभन्दा ढिलो: अरू कुनै पनि प्रोटोकलबाट जडान हुन नसकेमा मात्र प्रयोग गर्नुहोस्।''',
'si': '''නිර්දේශිතයි. FuzeVPN වේගවත්ම සම්බන්ධතාවය භාවිත කරන අතර, ඔබේ ජාලය එය අවහිර කරන්නේ නම් පමණක් ප්‍රොටෝකෝලය වෙනස් කරයි. ඔබට කිසිවක් සැකසීමට අවශ්‍ය නැත.
වේගවත්ම. නවීන සංකේතනය සමඟ ක්ෂණිකයටම ආසන්න සම්බන්ධතාවයක් සහ ඉහළ වේගයක්: දෛනික භාවිතයට, ස්ට්‍රීමිං සහ ගේමිං සඳහා සුදුසු තේරීම.
විශ්වාසදායක තේරීම. වසර විස්සකට වැඩි කාලයක් තිස්සේ පරීක්ෂාවට ලක් වූ, කිහිප වතාවක් විගණනය කරන ලද සහ විශ්වසනීයත්වය නිසා පිළිගත් ප්‍රොටෝකෝලයකි.
WireGuard අවහිර කරන ජාල සඳහා. වෙනත් ආකාරයකින් සම්බන්ධ වීම අසාර්ථක වුවහොත් පමණක් තෝරන්න.
අවසාන විකල්පය ලෙස, සියලු VPN අවහිර කරන ජාල සඳහා. අනෙකුත් ප්‍රොටෝකෝලවලට වඩා මන්දගාමීයි: වෙනත් කිසිදු ප්‍රොටෝකෝලයක් සම්බන්ධ නොවන්නේ නම් පමණක් භාවිත කරන්න.''',
'ta': '''பரிந்துரைக்கப்படுகிறது. FuzeVPN மிக வேகமான இணைப்பைப் பயன்படுத்துகிறது, உங்கள் நெட்வொர்க் அதைத் தடுத்தால் மட்டுமே நெறிமுறையை மாற்றுகிறது. நீங்கள் எதையும் அமைக்க வேண்டியதில்லை.
மிக வேகமானது. கிட்டத்தட்ட உடனடி இணைப்பு, அதிக வேகம், நவீன என்க்ரிப்ஷன்: அன்றாடப் பயன்பாடு, ஸ்ட்ரீமிங், கேமிங் ஆகியவற்றுக்குச் சிறந்த தேர்வு.
நம்பகமான தேர்வு. இருபது ஆண்டுகளுக்கும் மேலாக நிரூபிக்கப்பட்டு, பலமுறை தணிக்கை செய்யப்பட்டு, நம்பகத்தன்மைக்குப் பெயர் பெற்ற நெறிமுறை.
WireGuard-ஐத் தடுக்கும் நெட்வொர்க்குகளுக்கு. வேறு எந்த வகையிலும் இணைக்க முடியாவிட்டால் மட்டுமே இதைத் தேர்ந்தெடுக்கவும்.
கடைசி முயற்சியாக, அனைத்து VPN-களையும் தடுக்கும் நெட்வொர்க்குகளுக்கு. மற்ற நெறிமுறைகளை விட மெதுவானது: வேறு எந்த நெறிமுறையும் இணையாதபோது மட்டுமே பயன்படுத்தவும்.''',
'te': '''సిఫార్సు చేయబడింది. FuzeVPN అత్యంత వేగవంతమైన కనెక్షన్‌ను ఉపయోగిస్తుంది, మీ నెట్‌వర్క్ దాన్ని బ్లాక్ చేస్తేనే ప్రోటోకాల్‌ను మారుస్తుంది. మీరు ఏమీ సెట్ చేయాల్సిన అవసరం లేదు.
అత్యంత వేగవంతమైనది. దాదాపు తక్షణ కనెక్షన్, అధిక వేగం, ఆధునిక ఎన్‌క్రిప్షన్: రోజువారీ వినియోగానికి, స్ట్రీమింగ్‌కు, గేమింగ్‌కు సరైన ఎంపిక.
నమ్మదగిన ఎంపిక. ఇరవై ఏళ్లకు పైగా నిరూపితమై, అనేకసార్లు ఆడిట్ చేయబడి, విశ్వసనీయతకు పేరుగాంచిన ప్రోటోకాల్.
WireGuard‌ను బ్లాక్ చేసే నెట్‌వర్క్‌ల కోసం. ఇతర విధాలుగా కనెక్ట్ కాకపోతేనే దీన్ని ఎంచుకోండి.
చివరి ప్రయత్నంగా, అన్ని VPNలను బ్లాక్ చేసే నెట్‌వర్క్‌ల కోసం. ఇతర ప్రోటోకాల్‌ల కంటే నెమ్మదిగా ఉంటుంది: మరే ప్రోటోకాల్ కూడా కనెక్ట్ కాకపోతేనే ఉపయోగించండి.''',
'mr': '''शिफारस केलेले. FuzeVPN सर्वात वेगवान कनेक्शन वापरते आणि तुमच्या नेटवर्कने ते ब्लॉक केले तरच प्रोटोकॉल बदलते. तुम्हाला काहीही सेट करण्याची गरज नाही.
सर्वात वेगवान. जवळजवळ तत्काळ कनेक्शन आणि उच्च डेटा वेग, आधुनिक एन्क्रिप्शनसह: दैनंदिन वापर, स्ट्रीमिंग आणि गेमिंगसाठी योग्य पर्याय.
खात्रीशीर पर्याय. वीस वर्षांहून अधिक काळ सिद्ध झालेला, अनेक वेळा ऑडिट केलेला आणि विश्वासार्हतेसाठी ओळखला जाणारा प्रोटोकॉल.
WireGuard ब्लॉक करणाऱ्या नेटवर्कसाठी. इतर मार्गांनी कनेक्शन अयशस्वी झाले तरच हा निवडा.
शेवटचा पर्याय म्हणून, सर्व VPN ब्लॉक करणाऱ्या नेटवर्कसाठी. इतर प्रोटोकॉलपेक्षा हळू: इतर कोणताही प्रोटोकॉल कनेक्ट होत नसेल तरच वापरा.''',
'gu': '''ભલામણ કરેલ. FuzeVPN સૌથી ઝડપી કનેક્શનનો ઉપયોગ કરે છે અને તમારું નેટવર્ક તેને બ્લૉક કરે તો જ પ્રોટોકોલ બદલે છે. તમારે કંઈ પણ સેટ કરવાની જરૂર નથી.
સૌથી ઝડપી. લગભગ તાત્કાલિક કનેક્શન અને ઊંચી સ્પીડ, આધુનિક એન્ક્રિપ્શન સાથે: રોજિંદા ઉપયોગ, સ્ટ્રીમિંગ અને ગેમિંગ માટે યોગ્ય પસંદગી.
ભરોસાપાત્ર પસંદગી. વીસ વર્ષથી વધુ સમયથી પરખાયેલો પ્રોટોકોલ, ઘણી વખત ઑડિટ થયેલો અને તેની વિશ્વસનીયતા માટે જાણીતો.
WireGuard ને બ્લૉક કરતા નેટવર્ક્સ માટે. બીજી કોઈ રીતે કનેક્ટ ન થઈ શકાય તો જ આ પસંદ કરો.
છેલ્લા ઉપાય તરીકે, બધા VPN ને બ્લૉક કરતા નેટવર્ક્સ માટે. અન્ય પ્રોટોકોલ કરતાં ધીમો: બીજો કોઈ પ્રોટોકોલ કનેક્ટ ન થાય ત્યારે જ તેનો ઉપયોગ કરો.''',
'ha': '''An ba da shawara. FuzeVPN yana amfani da haɗi mafi sauri, kuma yana sauya protocol ne kawai idan hanyar sadarwarku ta toshe shi. Ba kwa buƙatar saita komai.
Mafi sauri. Haɗawa kusan nan take da saurin gudu mai yawa, tare da ɓoyewa ta zamani: zaɓin da ya dace don amfanin yau da kullum, streaming da wasanni.
Amintaccen zaɓi. Protocol da aka gwada sama da shekaru ashirin, an bincika shi sau da dama, kuma an san shi da amincinsa.
Don hanyoyin sadarwa da ke toshe WireGuard. Ku zaɓe shi kawai idan ba za ku iya haɗawa ta wata hanya ba.
A matsayin mafita ta ƙarshe, don hanyoyin sadarwa da ke toshe dukkan VPN. Ya fi sauran protocol jinkiri: ku yi amfani da shi kawai idan babu wani protocol da ya iya haɗawa.''',
'am': '''የሚመከር። FuzeVPN በጣም ፈጣኑን ግንኙነት ይጠቀማል፤ ፕሮቶኮሉን የሚቀይረው አውታረ መረብዎ ካገደው ብቻ ነው። ምንም ማስተካከል አያስፈልግዎትም።
በጣም ፈጣኑ። ወዲያውኑ የሚባል ግንኙነትና ከፍተኛ ፍጥነት ከዘመናዊ ምስጠራ ጋር፤ ለዕለት ተዕለት አጠቃቀም፣ ለስትሪሚንግ እና ለጨዋታዎች ትክክለኛው ምርጫ።
አስተማማኙ ምርጫ። ከሃያ ዓመታት በላይ የተፈተነ፣ በተደጋጋሚ ኦዲት የተደረገ እና በአስተማማኝነቱ የሚታወቅ ፕሮቶኮል።
WireGuardን ለሚያግዱ አውታረ መረቦች። ግንኙነቱ በሌላ መንገድ ካልተሳካ ብቻ ይምረጡት።
እንደ መጨረሻ አማራጭ፣ ሁሉንም VPNዎች ለሚያግዱ አውታረ መረቦች። ከሌሎቹ ፕሮቶኮሎች ቀርፋፋ ነው፤ ሌላ ምንም ፕሮቶኮል ካልተገናኘ ብቻ ይጠቀሙበት።''',
'hu': '''Ajánlott. A FuzeVPN a leggyorsabb kapcsolatot használja, és csak akkor vált protokollt, ha a hálózata blokkolja azt. Önnek semmit sem kell beállítania.
A leggyorsabb. Szinte azonnali kapcsolódás és nagy sebesség, modern titkosítással: ideális választás a mindennapi használatra, streaminghez és játékhoz.
A biztos választás. Több mint húsz éve bevált protokoll, amelyet már többször is auditáltak, és amely megbízhatóságáról ismert.
Olyan hálózatokhoz, amelyek blokkolják a WireGuardot. Csak akkor válassza, ha másként nem sikerül kapcsolódni.
Végső megoldásként, olyan hálózatokhoz, amelyek minden VPN-t blokkolnak. Lassabb a többi protokollnál: csak akkor használja, ha a többi protokoll egyikével sem sikerül kapcsolódni.''',
'bg': '''Препоръчително. FuzeVPN използва най-бързата връзка и сменя протокола само ако мрежата ви я блокира. Не е нужно да настройвате нищо.
Най-бързият. Почти мигновено свързване и високи скорости със съвременно криптиране: правилният избор за всеки ден, за стрийминг и игри.
Сигурният избор. Протокол, изпитан от над двадесет години, многократно одитиран и известен със своята надеждност.
За мрежи, които блокират WireGuard. Изберете го само ако иначе не успявате да се свържете.
В краен случай, за мрежи, които блокират всички VPN. По-бавен от останалите протоколи: използвайте го само ако никой друг протокол не успява да се свърже.''',
'fi': '''Suositeltu. FuzeVPN käyttää nopeinta yhteyttä ja vaihtaa protokollaa vain, jos verkkosi estää sen. Sinun ei tarvitse säätää mitään.
Nopein. Lähes välitön yhteys ja suuret nopeudet sekä moderni salaus: hyvä valinta arkikäyttöön, suoratoistoon ja pelaamiseen.
Varma valinta. Yli kaksikymmentä vuotta koeteltu protokolla, joka on auditoitu useaan kertaan ja joka tunnetaan luotettavuudestaan.
Verkkoihin, jotka estävät WireGuardin. Valitse tämä vain, jos yhteys ei muuten onnistu.
Viimeisenä keinona verkkoihin, jotka estävät kaikki VPN:t. Hitaampi kuin muut protokollat: käytä tätä vain, jos mikään muu protokolla ei saa yhteyttä.''',
'sk': '''Odporúčané. FuzeVPN používa najrýchlejšie pripojenie a protokol zmení, len ak ho vaša sieť blokuje. Nemusíte nič nastavovať.
Najrýchlejší. Takmer okamžité pripojenie a vysoké rýchlosti s moderným šifrovaním: správna voľba na každý deň, na streamovanie aj hranie hier.
Istá voľba. Protokol overený viac ako dvadsiatimi rokmi používania, opakovane auditovaný a známy svojou spoľahlivosťou.
Pre siete, ktoré blokujú WireGuard. Zvoľte ho, len ak sa inak nepripojíte.
Ako posledná možnosť pre siete, ktoré blokujú všetky VPN. Pomalší než ostatné protokoly: použite ho, len ak sa nepripojí žiadny iný.''',
'hr': '''Preporučeno. FuzeVPN koristi najbržu vezu i mijenja protokol samo ako je vaša mreža blokira. Ne morate ništa podešavati.
Najbrži. Gotovo trenutačno povezivanje i velike brzine uz suvremeno šifriranje: pravi izbor za svakodnevnu upotrebu, streaming i igranje.
Siguran izbor. Protokol provjeren kroz više od dvadeset godina, više puta revidiran i poznat po pouzdanosti.
Za mreže koje blokiraju WireGuard. Odaberite ga samo ako se drukčije ne možete povezati.
Kao krajnje rješenje, za mreže koje blokiraju sve VPN-ove. Sporiji od ostalih protokola: koristite ga samo ako se nijedan drugi ne može povezati.''',
'sr': '''Препоручено. FuzeVPN користи најбржу везу и мења протокол само ако је ваша мрежа блокира. Не морате ништа да подешавате.
Најбржи. Скоро тренутно повезивање и велике брзине, уз савремено шифровање: прави избор за свакодневну употребу, стриминг и игре.
Сигуран избор. Протокол проверен током више од двадесет година, више пута ревидиран и познат по својој поузданости.
За мреже које блокирају WireGuard. Изаберите га само ако повезивање иначе не успева.
Као последње решење, за мреже које блокирају све VPN-ове. Спорији од других протокола: користите га само ако се ниједан други не повеже.''',
'he': '''מומלץ. FuzeVPN משתמש בחיבור המהיר ביותר ומחליף פרוטוקול רק אם הרשת שלך חוסמת אותו. אין צורך להגדיר דבר.
המהיר ביותר. התחברות כמעט מיידית ומהירויות גבוהות, עם הצפנה מודרנית: הבחירה הנכונה לשימוש יומיומי, לסטרימינג ולמשחקים.
הבחירה הבטוחה. פרוטוקול שהוכיח את עצמו כבר יותר מעשרים שנה, שעבר ביקורות אבטחה מספר פעמים וידוע באמינותו.
לרשתות שחוסמות את WireGuard. יש לבחור בו רק אם לא ניתן להתחבר בדרך אחרת.
כמוצא אחרון, לרשתות שחוסמות כל VPN. איטי יותר משאר הפרוטוקולים: יש להשתמש בו רק אם אף פרוטוקול אחר לא מתחבר.''',
'pa': '''ਸਿਫ਼ਾਰਸ਼ੀ। FuzeVPN ਸਭ ਤੋਂ ਤੇਜ਼ ਕਨੈਕਸ਼ਨ ਵਰਤਦਾ ਹੈ ਅਤੇ ਪ੍ਰੋਟੋਕੋਲ ਸਿਰਫ਼ ਤਾਂ ਹੀ ਬਦਲਦਾ ਹੈ ਜੇ ਤੁਹਾਡਾ ਨੈੱਟਵਰਕ ਉਸਨੂੰ ਬਲੌਕ ਕਰਦਾ ਹੈ। ਤੁਹਾਨੂੰ ਕੁਝ ਵੀ ਸੈੱਟ ਕਰਨ ਦੀ ਲੋੜ ਨਹੀਂ।
ਸਭ ਤੋਂ ਤੇਜ਼। ਲਗਭਗ ਤੁਰੰਤ ਕਨੈਕਸ਼ਨ ਅਤੇ ਉੱਚ ਸਪੀਡ, ਆਧੁਨਿਕ ਇਨਕ੍ਰਿਪਸ਼ਨ ਦੇ ਨਾਲ: ਰੋਜ਼ਾਨਾ ਵਰਤੋਂ, ਸਟ੍ਰੀਮਿੰਗ ਅਤੇ ਗੇਮਿੰਗ ਲਈ ਸਹੀ ਚੋਣ।
ਭਰੋਸੇਮੰਦ ਚੋਣ। ਵੀਹ ਸਾਲਾਂ ਤੋਂ ਵੱਧ ਸਮੇਂ ਤੋਂ ਪਰਖਿਆ ਹੋਇਆ ਪ੍ਰੋਟੋਕੋਲ, ਕਈ ਵਾਰ ਆਡਿਟ ਕੀਤਾ ਗਿਆ ਅਤੇ ਆਪਣੀ ਭਰੋਸੇਯੋਗਤਾ ਲਈ ਜਾਣਿਆ ਜਾਂਦਾ ਹੈ।
WireGuard ਨੂੰ ਬਲੌਕ ਕਰਨ ਵਾਲੇ ਨੈੱਟਵਰਕਾਂ ਲਈ। ਇਸਨੂੰ ਸਿਰਫ਼ ਤਾਂ ਹੀ ਚੁਣੋ ਜੇ ਕਨੈਕਸ਼ਨ ਹੋਰ ਕਿਸੇ ਤਰੀਕੇ ਨਾਲ ਅਸਫਲ ਹੁੰਦਾ ਹੈ।
ਆਖ਼ਰੀ ਉਪਾਅ ਵਜੋਂ, ਸਾਰੇ VPN ਬਲੌਕ ਕਰਨ ਵਾਲੇ ਨੈੱਟਵਰਕਾਂ ਲਈ। ਹੋਰ ਪ੍ਰੋਟੋਕੋਲਾਂ ਨਾਲੋਂ ਹੌਲੀ: ਇਸਨੂੰ ਸਿਰਫ਼ ਤਾਂ ਹੀ ਵਰਤੋ ਜੇ ਹੋਰ ਕੋਈ ਵੀ ਪ੍ਰੋਟੋਕੋਲ ਕਨੈਕਟ ਨਹੀਂ ਹੁੰਦਾ।''',
'kn': '''ಶಿಫಾರಸು ಮಾಡಲಾಗಿದೆ. FuzeVPN ಅತ್ಯಂತ ವೇಗದ ಸಂಪರ್ಕವನ್ನು ಬಳಸುತ್ತದೆ ಮತ್ತು ನಿಮ್ಮ ನೆಟ್‌ವರ್ಕ್ ಅದನ್ನು ನಿರ್ಬಂಧಿಸಿದರೆ ಮಾತ್ರ ಪ್ರೋಟೋಕಾಲ್ ಬದಲಾಯಿಸುತ್ತದೆ. ನೀವು ಏನನ್ನೂ ಹೊಂದಿಸಬೇಕಾಗಿಲ್ಲ.
ಅತ್ಯಂತ ವೇಗದ್ದು. ಬಹುತೇಕ ತಕ್ಷಣದ ಸಂಪರ್ಕ ಮತ್ತು ಹೆಚ್ಚಿನ ವೇಗ, ಆಧುನಿಕ ಎನ್‌ಕ್ರಿಪ್ಶನ್‌ನೊಂದಿಗೆ: ದೈನಂದಿನ ಬಳಕೆ, ಸ್ಟ್ರೀಮಿಂಗ್ ಮತ್ತು ಗೇಮಿಂಗ್‌ಗೆ ಸೂಕ್ತ ಆಯ್ಕೆ.
ವಿಶ್ವಾಸಾರ್ಹ ಆಯ್ಕೆ. ಇಪ್ಪತ್ತು ವರ್ಷಗಳಿಗೂ ಹೆಚ್ಚು ಕಾಲದಿಂದ ಪರೀಕ್ಷಿಸಲ್ಪಟ್ಟ, ಹಲವು ಬಾರಿ ಆಡಿಟ್ ಮಾಡಲಾದ ಮತ್ತು ವಿಶ್ವಾಸಾರ್ಹತೆಗೆ ಹೆಸರಾದ ಪ್ರೋಟೋಕಾಲ್.
WireGuard ಅನ್ನು ನಿರ್ಬಂಧಿಸುವ ನೆಟ್‌ವರ್ಕ್‌ಗಳಿಗಾಗಿ. ಬೇರೆ ರೀತಿಯಲ್ಲಿ ಸಂಪರ್ಕ ವಿಫಲವಾದರೆ ಮಾತ್ರ ಇದನ್ನು ಆಯ್ಕೆಮಾಡಿ.
ಕೊನೆಯ ಆಯ್ಕೆಯಾಗಿ, ಎಲ್ಲಾ VPNಗಳನ್ನು ನಿರ್ಬಂಧಿಸುವ ನೆಟ್‌ವರ್ಕ್‌ಗಳಿಗಾಗಿ. ಇತರ ಪ್ರೋಟೋಕಾಲ್‌ಗಳಿಗಿಂತ ನಿಧಾನ: ಬೇರೆ ಯಾವುದೇ ಪ್ರೋಟೋಕಾಲ್ ಸಂಪರ್ಕಗೊಳ್ಳದಿದ್ದರೆ ಮಾತ್ರ ಇದನ್ನು ಬಳಸಿ.''',
'ml': '''ശുപാർശ ചെയ്യുന്നത്. FuzeVPN ഏറ്റവും വേഗതയേറിയ കണക്ഷൻ ഉപയോഗിക്കുന്നു, നിങ്ങളുടെ നെറ്റ്‌വർക്ക് അത് തടയുകയാണെങ്കിൽ മാത്രമേ പ്രോട്ടോക്കോൾ മാറ്റുകയുള്ളൂ. നിങ്ങൾ ഒന്നും ക്രമീകരിക്കേണ്ടതില്ല.
ഏറ്റവും വേഗതയേറിയത്. ഏതാണ്ട് തൽക്ഷണ കണക്ഷനും ഉയർന്ന ഡാറ്റാ വേഗതയും, ആധുനിക എൻക്രിപ്ഷനോടൊപ്പം: ദൈനംദിന ഉപയോഗത്തിനും സ്ട്രീമിംഗിനും ഗെയിമിംഗിനും അനുയോജ്യമായ തിരഞ്ഞെടുപ്പ്.
സുരക്ഷിതമായ തിരഞ്ഞെടുപ്പ്. ഇരുപത് വർഷത്തിലേറെയായി മികവ് തെളിയിച്ച, പലതവണ ഓഡിറ്റ് ചെയ്യപ്പെട്ട, വിശ്വാസ്യതയ്ക്ക് പേരുകേട്ട പ്രോട്ടോക്കോൾ.
WireGuard തടയുന്ന നെറ്റ്‌വർക്കുകൾക്കായി. മറ്റ് രീതികളിൽ കണക്ഷൻ പരാജയപ്പെട്ടാൽ മാത്രം ഇത് തിരഞ്ഞെടുക്കുക.
അവസാന ആശ്രയമായി, എല്ലാ VPN-കളും തടയുന്ന നെറ്റ്‌വർക്കുകൾക്കായി. മറ്റ് പ്രോട്ടോക്കോളുകളെക്കാൾ വേഗത കുറവാണ്: മറ്റൊരു പ്രോട്ടോക്കോളും കണക്റ്റ് ആകുന്നില്ലെങ്കിൽ മാത്രം ഉപയോഗിക്കുക.''',
'or': '''ସୁପାରିଶ କରାଯାଇଛି। FuzeVPN ସବୁଠାରୁ ଦ୍ରୁତ ସଂଯୋଗ ବ୍ୟବହାର କରେ ଏବଂ କେବଳ ଆପଣଙ୍କ ନେଟୱାର୍କ ତାହାକୁ ଅବରୋଧ କଲେ ହିଁ ପ୍ରୋଟୋକଲ ବଦଳାଏ। ଆପଣଙ୍କୁ କିଛି ସେଟ୍ କରିବାକୁ ପଡ଼ିବ ନାହିଁ।
ସବୁଠାରୁ ଦ୍ରୁତ। ପ୍ରାୟ ତତ୍କ୍ଷଣାତ୍ ସଂଯୋଗ ଏବଂ ଉଚ୍ଚ ସ୍ପିଡ୍, ଆଧୁନିକ ଏନକ୍ରିପ୍ସନ୍ ସହିତ: ଦୈନନ୍ଦିନ ବ୍ୟବହାର, ଷ୍ଟ୍ରିମିଂ ଏବଂ ଗେମିଂ ପାଇଁ ସଠିକ୍ ପସନ୍ଦ।
ନିର୍ଭରଯୋଗ୍ୟ ବିକଳ୍ପ। କୋଡ଼ିଏ ବର୍ଷରୁ ଅଧିକ ସମୟ ଧରି ପରୀକ୍ଷିତ ଏକ ପ୍ରୋଟୋକଲ, ଏକାଧିକ ଥର ଅଡିଟ୍ କରାଯାଇଛି ଏବଂ ଏହାର ବିଶ୍ୱସନୀୟତା ପାଇଁ ଜଣାଶୁଣା।
WireGuard ଅବରୋଧ କରୁଥିବା ନେଟୱାର୍କ ପାଇଁ। କେବଳ ଅନ୍ୟ ଉପାୟରେ ସଂଯୋଗ ବିଫଳ ହେଲେ ହିଁ ଏହାକୁ ବାଛନ୍ତୁ।
ଶେଷ ଉପାୟ ଭାବେ, ସମସ୍ତ VPN ଅବରୋଧ କରୁଥିବା ନେଟୱାର୍କ ପାଇଁ। ଅନ୍ୟ ପ୍ରୋଟୋକଲଗୁଡ଼ିକ ଅପେକ୍ଷା ଧୀର: କେବଳ ଅନ୍ୟ କୌଣସି ପ୍ରୋଟୋକଲ ସଂଯୋଗ ନ ହେଲେ ହିଁ ଏହାକୁ ବ୍ୟବହାର କରନ୍ତୁ।''',
'ps': '''سپارښتل شوی. FuzeVPN تر ټولو چټک اتصال کاروي او پروتوکول یوازې هغه وخت بدلوي چې ستاسو شبکه یې بند کړي. تاسو ته د هېڅ شي د تنظیمولو اړتیا نشته.
تر ټولو چټک. نږدې سمدستي اتصال او لوړ سرعت، له عصري کوډ کولو سره: د ورځني کارونې، سټریمینګ او لوبو لپاره سم انتخاب.
ډاډمن انتخاب. یو پروتوکول چې له شلو کلونو زیات وخت راهیسې ازمول شوی، څو ځله پلټل شوی او د خپل باوري والي له امله پېژندل شوی دی.
د هغو شبکو لپاره چې WireGuard بندوي. یوازې هغه وخت یې وټاکئ چې اتصال په بله لاره ناکام شي.
د وروستۍ چارې په توګه، د هغو شبکو لپاره چې ټول VPNونه بندوي. له نورو پروتوکولونو ورو دی: یوازې هغه وخت یې وکاروئ چې بل هېڅ پروتوکول وصل نه شي.''',
'lt': '''Rekomenduojama. FuzeVPN naudoja greičiausią ryšį ir protokolą keičia tik tuo atveju, jei jūsų tinklas šį ryšį blokuoja. Jums nieko nereikia nustatyti.
Greičiausias. Beveik akimirksniu užmezgamas ryšys, didelė duomenų perdavimo sparta ir modernus šifravimas: tinkamas pasirinkimas kasdieniam naudojimui, transliacijoms ir žaidimams.
Saugus pasirinkimas. Per daugiau nei dvidešimt metų išbandytas protokolas, kelis kartus audituotas ir garsėjantis patikimumu.
Tinklams, kurie blokuoja WireGuard. Rinkitės jį tik tuo atveju, jei kitaip prisijungti nepavyksta.
Paskutinė išeitis – tinklams, kurie blokuoja visus VPN. Lėtesnis už kitus protokolus: naudokite tik tuo atveju, jei nepavyksta prisijungti jokiu kitu.''',
'lv': '''Ieteicams. FuzeVPN izmanto ātrāko savienojumu un maina protokolu tikai tad, ja jūsu tīkls šo savienojumu bloķē. Jums nekas nav jāiestata.
Ātrākais. Gandrīz acumirklīgs savienojums un augsts datu pārraides ātrums ar modernu šifrēšanu: īstā izvēle ikdienai, straumēšanai un spēlēm.
Drošā izvēle. Vairāk nekā divdesmit gadu laikā pārbaudīts protokols, vairākkārt auditēts un atzīts par uzticamu.
Tīkliem, kas bloķē WireGuard. Izvēlieties to tikai tad, ja citādi savienojumu neizdodas izveidot.
Pēdējā iespēja – tīkliem, kas bloķē visus VPN. Lēnāks par citiem protokoliem: izmantojiet tikai tad, ja ar citiem savienojumu izveidot neizdodas.''',
'et': '''Soovitatav. FuzeVPN kasutab kiireimat ühendust ja vahetab protokolli ainult siis, kui teie võrk selle blokeerib. Teil pole vaja midagi seadistada.
Kõige kiirem. Peaaegu kohene ühendus ja suur kiirus koos tänapäevase krüptimisega: hea valik igapäevaseks kasutamiseks, voogedastuseks ja mängimiseks.
Kindel valik. Üle kahekümne aasta end tõestanud protokoll, mida on korduvalt auditeeritud ja mis on tuntud oma töökindluse poolest.
Võrkudele, mis blokeerivad WireGuardi. Valige see ainult siis, kui muul viisil ühendus ei õnnestu.
Viimase abinõuna võrkudele, mis blokeerivad kõik VPN-id. Aeglasem kui teised protokollid: kasutage seda ainult siis, kui ükski teine ühendust ei loo.''',
'sl': '''Priporočeno. FuzeVPN uporablja najhitrejšo povezavo in protokol zamenja le, če jo vaše omrežje blokira. Ničesar vam ni treba nastavljati.
Najhitrejši. Skoraj takojšnja povezava in visoke hitrosti s sodobnim šifriranjem: prava izbira za vsakdanjo uporabo, pretakanje in igre.
Varna izbira. Protokol, preizkušen že več kot dvajset let, večkrat revidiran in znan po svoji zanesljivosti.
Za omrežja, ki blokirajo WireGuard. Izberite ga le, če povezava drugače ne uspe.
Kot skrajna rešitev za omrežja, ki blokirajo vse VPN-je. Počasnejši od drugih protokolov: uporabite ga le, če se noben drug ne poveže.''',
'sq': '''Rekomandohet. FuzeVPN përdor lidhjen më të shpejtë dhe ndryshon protokollin vetëm nëse rrjeti juaj e bllokon atë. Nuk keni nevojë të rregulloni asgjë.
Më i shpejti. Lidhje pothuajse e menjëhershme dhe shpejtësi të larta, me enkriptim modern: zgjedhja e duhur për përdorim të përditshëm, për streaming dhe lojëra.
Zgjedhja e sigurt. Një protokoll i provuar prej më shumë se njëzet vitesh, i audituar disa herë dhe i njohur për besueshmërinë e tij.
Për rrjetet që bllokojnë WireGuard. Zgjidheni vetëm nëse përndryshe lidhja dështon.
Si zgjidhje e fundit, për rrjetet që bllokojnë të gjitha VPN-të. Më i ngadaltë se protokollet e tjera: përdoreni vetëm nëse nuk lidhet asnjë tjetër.''',
'kk': '''Ұсынылады. FuzeVPN ең жылдам қосылымды пайдаланады және желіңіз оны бұғаттаған жағдайда ғана протоколды ауыстырады. Ештеңе баптаудың қажеті жоқ.
Ең жылдамы. Бірден дерлік қосылу және жоғары жылдамдық, заманауи шифрлаумен: күнделікті пайдалануға, стриминг пен ойындарға оңтайлы таңдау.
Сенімді таңдау. Жиырма жылдан астам уақыт бойы сыналған, бірнеше рет аудиттен өткен және сенімділігімен танымал протокол.
WireGuard-ты бұғаттайтын желілер үшін. Басқа жолмен қосылу мүмкін болмаған жағдайда ғана таңдаңыз.
Соңғы амал ретінде, барлық VPN-ді бұғаттайтын желілер үшін. Басқа протоколдарға қарағанда баяуырақ: басқа ешбір протокол қосылмаған жағдайда ғана пайдаланыңыз.''',
'az': '''Tövsiyə olunur. FuzeVPN ən sürətli bağlantıdan istifadə edir və protokolu yalnız şəbəkəniz onu bloklayarsa dəyişir. Heç nəyi tənzimləməyinizə ehtiyac yoxdur.
Ən sürətlisi. Müasir şifrələmə ilə demək olar ki, ani bağlantı və yüksək sürət: gündəlik istifadə, striminq və oyunlar üçün doğru seçim.
Etibarlı seçim. İyirmi ildən artıq müddətdə sınaqdan çıxmış, dəfələrlə audit edilmiş və etibarlılığı ilə tanınan protokol.
WireGuard-ı bloklayan şəbəkələr üçün. Yalnız başqa yolla qoşulmaq alınmadıqda seçin.
Son çarə olaraq, bütün VPN-ləri bloklayan şəbəkələr üçün. Digər protokollardan daha yavaşdır: yalnız heç bir digər protokol qoşulmadıqda istifadə edin.''',
'hy': '''Խորհուրդ է տրվում։ FuzeVPN-ն օգտագործում է ամենաարագ կապը և փոխում է արձանագրությունը միայն այն դեպքում, եթե Ձեր ցանցն այն արգելափակում է։ Դուք ոչինչ կարգավորելու կարիք չունեք։
Ամենաարագը։ Գրեթե ակնթարթային միացում և բարձր արագություն՝ ժամանակակից գաղտնագրմամբ։ Ճիշտ ընտրություն ամենօրյա օգտագործման, սթրիմինգի և խաղերի համար։
Վստահելի ընտրություն։ Ավելի քան քսան տարի փորձված արձանագրություն, որը բազմիցս աուդիտի է ենթարկվել և հայտնի է իր հուսալիությամբ։
WireGuard-ն արգելափակող ցանցերի համար։ Ընտրեք այն միայն այն դեպքում, եթե այլ կերպ միանալ չի հաջողվում։
Որպես վերջին միջոց՝ բոլոր VPN-ներն արգելափակող ցանցերի համար։ Ավելի դանդաղ է, քան մյուս արձանագրությունները։ Օգտագործեք այն միայն այն դեպքում, եթե մյուսներից ոչ մեկը չի միանում։''',
'ka': '''რეკომენდებულია. FuzeVPN იყენებს ყველაზე სწრაფ კავშირს და პროტოკოლს მხოლოდ მაშინ ცვლის, თუ თქვენი ქსელი მას ბლოკავს. არაფრის დაყენება არ გჭირდებათ.
ყველაზე სწრაფი. თითქმის მყისიერი დაკავშირება და მაღალი სიჩქარე თანამედროვე დაშიფვრით: კარგი არჩევანი ყოველდღიური გამოყენებისთვის, სტრიმინგისა და თამაშებისთვის.
სანდო არჩევანი. ოც წელზე მეტი ხნის განმავლობაში გამოცდილი პროტოკოლი, რომელმაც არაერთი აუდიტი გაიარა და საიმედოობით არის ცნობილი.
ქსელებისთვის, რომლებიც WireGuard-ს ბლოკავს. აირჩიეთ მხოლოდ მაშინ, თუ სხვა გზით დაკავშირება ვერ ხერხდება.
უკიდურეს შემთხვევაში, ქსელებისთვის, რომლებიც ყველა VPN-ს ბლოკავს. სხვა პროტოკოლებზე ნელია: გამოიყენეთ მხოლოდ მაშინ, თუ სხვა ვერცერთი პროტოკოლით დაკავშირება ვერ ხერხდება.''',
'lo': '''ແນະນຳ. FuzeVPN ຈະໃຊ້ການເຊື່ອມຕໍ່ທີ່ໄວທີ່ສຸດ ແລະ ຈະປ່ຽນໂປໂຕຄອນສະເພາະເມື່ອເຄືອຂ່າຍຂອງທ່ານປິດກັ້ນການເຊື່ອມຕໍ່ນັ້ນເທົ່ານັ້ນ. ທ່ານບໍ່ຈຳເປັນຕ້ອງຕັ້ງຄ່າຫຍັງເລີຍ.
ໄວທີ່ສຸດ. ເຊື່ອມຕໍ່ໄດ້ເກືອບທັນທີ ແລະ ມີຄວາມໄວສູງ ພ້ອມການເຂົ້າລະຫັດທີ່ທັນສະໄໝ: ເປັນຕົວເລືອກທີ່ເໝາະສົມສຳລັບການໃຊ້ງານປະຈຳວັນ, ການສະຕຣີມ ແລະ ການຫຼິ້ນເກມ.
ທາງເລືອກທີ່ໝັ້ນໃຈໄດ້. ໂປໂຕຄອນທີ່ຜ່ານການພິສູດມາຫຼາຍກວ່າຊາວປີ, ໄດ້ຮັບການກວດສອບຫຼາຍຄັ້ງ ແລະ ເປັນທີ່ຍອມຮັບໃນດ້ານຄວາມໜ້າເຊື່ອຖື.
ສຳລັບເຄືອຂ່າຍທີ່ປິດກັ້ນ WireGuard. ເລືອກໃຊ້ສະເພາະເມື່ອບໍ່ສາມາດເຊື່ອມຕໍ່ດ້ວຍວິທີອື່ນໄດ້ເທົ່ານັ້ນ.
ທາງເລືອກສຸດທ້າຍ ສຳລັບເຄືອຂ່າຍທີ່ປິດກັ້ນ VPN ທັງໝົດ. ຊ້າກວ່າໂປໂຕຄອນອື່ນໆ: ໃຊ້ສະເພາະເມື່ອບໍ່ມີໂປໂຕຄອນອື່ນໃດເຊື່ອມຕໍ່ໄດ້ເທົ່ານັ້ນ.''',
'mg': '''Atolotra. Ny fifandraisana haingana indrindra no ampiasain’ny FuzeVPN, ary tsy manova protocole izy raha tsy misakana izany ny tambajotranao. Tsy mila manamboatra na inona na inona ianao.
Ny haingana indrindra. Fifandraisana saika avy hatrany sy hafainganam-pandeha ambony, miaraka amin’ny fanakodiana maoderina: safidy mety ho an’ny fampiasana andavanandro, ny streaming ary ny lalao.
Safidy azo antoka. Protocole voazaha toetra nandritra ny roapolo taona mahery, voamarina imbetsaka ary malaza noho ny fahatokiana azy.
Ho an’ny tambajotra misakana ny WireGuard. Safidio ihany izy raha tsy mety ny fifandraisana amin’ny fomba hafa.
Vahaolana farany, ho an’ny tambajotra misakana ny VPN rehetra. Miadana kokoa noho ireo protocole hafa: ampiasao ihany raha tsy misy protocole hafa mahavita mifandray.''',
'so': '''Waa lagu talinayaa. FuzeVPN waxay isticmaashaa xiriirka ugu xawaaraha badan, waxayna beddeshaa borotokoolka oo keliya haddii shabakaddaadu xannibto. Uma baahnid inaad wax dejiso.
Kan ugu xawaaraha badan. Xiriir ku dhowaad isla markiiba ah iyo xawaare sare, oo leh sireyn casri ah: doorashada saxda ah ee isticmaalka maalinlaha ah, streaming-ka iyo ciyaaraha.
Doorashada la isku hallayn karo. Borotokool la tijaabiyey muddo ka badan labaatan sano, dhowr jeer la baaray, laguna yaqaan in lagu kalsoonaan karo.
Loogu talagalay shabakadaha xannibaya WireGuard. Dooro oo keliya haddii xiriirku si kale u guuldarraysto.
Xalka ugu dambeeya, loogu talagalay shabakadaha xannibaya dhammaan VPN-yada. Wuu ka gaabsan yahay borotokoolada kale: isticmaal oo keliya haddii aanu borotokool kale ku xirmin.''',
'yo': '''A dámọ̀ràn rẹ̀. FuzeVPN máa ń lo ìsopọ̀ tó yára jù lọ, ó sì máa ń yí ìlànà padà kìkì tí nẹ́tíwọ́ọ̀kì yín bá dí i. Ẹ kò nílò láti ṣètò ohunkóhun.
Èyí tó yára jù lọ. Ìsopọ̀ tó fẹ́rẹ̀ẹ́ jẹ́ lójú ẹsẹ̀ àti ìyára gíga, pẹ̀lú ìpàrokò ìgbàlódé: àṣàyàn tó tọ́ fún lílò ojoojúmọ́, fún streaming àti fún géèmù.
Àṣàyàn tó dájú. Ìlànà tí a ti dánwò fún ohun tó ju ogún ọdún lọ, tí a ti ṣàyẹ̀wò rẹ̀ ní ìgbà mélòó kan, tí a sì mọ̀ sí èyí tó ṣeé gbẹ́kẹ̀lé.
Fún àwọn nẹ́tíwọ́ọ̀kì tó ń dí WireGuard. Ẹ yàn án kìkì tí ìsopọ̀ kò bá ṣeé ṣe lọ́nà mìíràn.
Gẹ́gẹ́ bí ọ̀nà ìkẹyìn, fún àwọn nẹ́tíwọ́ọ̀kì tó ń dí gbogbo VPN. Ó lọ́ra ju àwọn ìlànà mìíràn lọ: ẹ lò ó kìkì tí kò bá sí ìlànà mìíràn tó lè sopọ̀.''',
'ig': '''A na-akwado ya. FuzeVPN na-eji njikọ kachasị ọsọ, ọ na-agbanwekwa protocol naanị ma ọ bụrụ na netwọk gị egbochie ya. Ọ dịghị ihe ị ga-edozi.
Nke kachasị ọsọ. Njikọ fọrọ nke nta ka ọ bụrụ ozugbo na ọsọ dị elu, ya na izo ozi nke oge a: nhọrọ kacha mma maka ojiji kwa ụbọchị, streaming na egwuregwu.
Nhọrọ a pụrụ ịtụkwasị obi. Protocol e nwalere ihe karịrị afọ iri abụọ, e nyochala ya ọtụtụ ugboro, a makwaara ya maka ntụkwasị obi ya.
Maka netwọk ndị na-egbochi WireGuard. Họrọ ya naanị ma ọ bụrụ na ị nweghị ike ijikọ n’ụzọ ọzọ.
Dị ka ụzọ ikpeazụ, maka netwọk ndị na-egbochi VPN niile. Ọ dị nwayọ karịa protocol ndị ọzọ: jiri ya naanị ma ọ bụrụ na ọ dịghị protocol ọzọ na-ejikọ.''',
'rw': '''Ni byo dusaba. FuzeVPN ikoresha ihuza ryihuta kurusha ayandi, igahindura porotokole gusa iyo umuyoboro wanyu uribujije. Nta cyo mukeneye gutunganya.
Yihuta kurusha izindi. Guhuza hafi ako kanya n’umuvuduko wo hejuru, hamwe n’ihishwa ry’amakuru rigezweho: amahitamo meza yo gukoresha buri munsi, kuri streaming n’imikino.
Ihitamo ryizewe. Porotokole imaze imyaka irenga makumyabiri igeragezwa, yagenzuwe inshuro nyinshi kandi izwiho kwizerwa.
Ku miyoboro ibuza WireGuard. Muyihitemo gusa iyo kwihuza binaniranye ukundi.
Nk’amahitamo ya nyuma, ku miyoboro ibuza VPN zose. Iratinda kurusha izindi porotokole: muyikoreshe gusa iyo nta yindi ibasha kwihuza.''',
}


def require(condition, message):
    # Explicit checks survive python -O and PYTHONOPTIMIZE; assert does not.
    if not condition:
        raise SystemExit(f'Protocol copy update refused: {message}')


packs = sorted((ROOT / 'lib/l10n/translations').glob('*.json'))
require(len(TEXTS) == 70 and len(packs) == 70, f'{len(TEXTS)} languages for {len(packs)} packs')
updates = {}
for path in packs:
    language = path.stem
    require(language in TEXTS, f'{language}: no texts')
    texts = TEXTS[language].splitlines()
    require(len(texts) == len(KEYS) and len(set(texts)) == len(KEYS), f'{language}: {len(texts)} texts for {len(KEYS)} choices')
    pack = json.loads(path.read_text(encoding='utf-8-sig'))
    arb = pack['arb']
    for key, text in zip(KEYS, texts, strict=True):
        require(text.strip() == text and text and not set(text) & set("{}'#<>"), f'{language}: invalid {key}')
        require(key in arb, f'{language}: no {key}')
        arb[key] = text
    require('WireGuard' in arb['connection_protocolAmneziaWgHint'], f'{language}: AmneziaWG is not compared with WireGuard')
    require('VPN' in arb['connection_protocolStealthHint'], f'{language}: Stealth does not say what it gets through')
    pack['arb'] = {key: value for key, value in arb.items() if key.removeprefix('@') not in REMOVED}
    updates[path] = json.dumps(pack, ensure_ascii=False, indent=2) + chr(10)
for path, content in updates.items():
    path.write_text(content, encoding='utf-8')
print(f'Set the {len(KEYS)} protocol descriptions and removed {len(REMOVED)} retired texts in {len(updates)} language packs.')
