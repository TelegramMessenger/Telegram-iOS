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
for f in *.wav; do
    printf '%s ' "$f"
    afinfo "$f" | grep -E "estimated duration" | sed 's/.*: //'
done
