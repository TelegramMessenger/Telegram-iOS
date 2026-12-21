#!/bin/bash
# Regenerates the test clips with the macOS voices: 16 kHz mono 16-bit WAV, as the dictation hears audio.
# Run from this directory. The clips are checked in; this script is how they were made.
set -e
cd "$(dirname "$0")"
make() {
    say -v "$1" --file-format=WAVE --data-format=LEI16@16000 -o "$2" "$3"
}
make Samantha en.wav "The weather in London is cold and rainy today, so I will stay at home and read a book."
make Milena ru.wav "Сегодня в Москве холодно и идёт дождь, поэтому я останусь дома и почитаю книгу."
make Lesya uk.wav "Сьогодні в Києві холодно і йде дощ, тому я залишуся вдома і почитаю книжку."
# At least 3 s of English, so the first 2 s language window is entirely English.
make Samantha en-short.wav "Hello, how are you doing today? I hope that everything is fine with you."
make Milena ru-long.wav "Сегодня в Москве холодно и идёт дождь, поэтому я останусь дома и почитаю книгу. Завтра мы поедем на дачу к бабушке и будем собирать яблоки в саду."
# For the Apple-recognizer run (Task 6 of the stage-1 plan).
make Anna de.wav "Heute ist es in Berlin kalt und es regnet, deshalb bleibe ich zu Hause und lese ein Buch."
# A short phrase: more than 1 s of speech (the pause pick) and less than 2 s (the first regular check).
make Samantha en-phrase.wav "Okay, on my way."
# Portuguese, outside the usual candidates: a dictation must still find it.
make Luciana pt.wav "Hoje está frio em Lisboa e está chovendo, por isso vou ficar em casa e ler um livro."
# Arabic: tinylid v12 has no Arabic class, only `other`, which stands for a candidate it can't name.
make Majed ar.wav "مرحبا، كيف حالك اليوم؟ أنا بخير، شكرا لك. سأذهب إلى السوق بعد الظهر لشراء بعض الفواكه والخضروات."
# Long recordings for the whole-file pass: short sentences with 1.2 s pauses (`[[slnc]]`: pieces the end-of-turn head
# ends), then a stretch of more than 30 s held together by commas only (pieces cut at the cap), ending mid-sentence
# (the closing check). The golden transcripts of `FileGoldenTests` read them.
make Samantha en-talk.wav "The museum opens at nine in the morning. [[slnc 1200]] Tickets are sold at the main entrance. [[slnc 1200]] Children under twelve come in for free. [[slnc 1200]] The cafe on the ground floor closes at five. [[slnc 1200]] On the second floor you will find the old maps of the city, the drawings of the first bridges, the letters the engineers wrote to their families while the river was rising, the tools they carried down to the water every morning, the boats they built from the timber of the northern forests, the songs the workers sang on the long evenings by the fire, the plans for the railway that never came, the photographs of the great flood and the families who left their homes, the clocks that stopped on the night the old dam broke, the maps of the villages that now lie under the lake, the newspapers that called the project a folly, and the small brass medal that the city gave to the last engineer when he finally retired after forty years of work on the river and the bridges and the roads that still carry the people of this valley to the markets and the schools and the stations where"
make Milena ru-talk.wav "Музей открывается в девять утра. [[slnc 1200]] Билеты продаются у главного входа. [[slnc 1200]] Дети до двенадцати лет проходят бесплатно. [[slnc 1200]] Кафе на первом этаже закрывается в пять. [[slnc 1200]] На втором этаже вы увидите старые карты города, чертежи первых мостов, письма, которые инженеры писали своим семьям, пока поднималась река, инструменты, которые они каждое утро несли к воде, лодки, построенные из северного леса, песни, которые рабочие пели долгими вечерами у костра, планы железной дороги, которая так и не пришла, фотографии большого наводнения и семей, покинувших свои дома, часы, остановившиеся в ночь, когда прорвало старую плотину, карты деревень, которые теперь лежат на дне озера, газеты, называвшие весь проект безумием, и маленькую медную медаль, которую город вручил последнему инженеру, когда он наконец ушёл на покой после сорока лет работы на реке, на мостах и на дорогах, которые до сих пор везут жителей этой долины к рынкам, к школам и к вокзалам, где"
for f in *.wav; do
    printf '%s ' "$f"
    afinfo "$f" | grep -E "estimated duration" | sed 's/.*: //'
done
