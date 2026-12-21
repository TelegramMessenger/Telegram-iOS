"""The generated plural accessors' lookup order (`getPluralized` in GenerateStrings.py).

Generates PresentationStrings from a small Localizable.strings, compiles the generated .m on the Mac with a
harness that includes it (its lookup functions are static), and reads plural strings through it.

Run: python3 -m unittest discover -s build-system/GenerateStrings/tests -v
"""

import json
import os
import shutil
import subprocess
import tempfile
import unittest

GENERATE_STRINGS_DIR = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
REPO_ROOT = os.path.dirname(os.path.dirname(GENERATE_STRINGS_DIR))
PLURALIZATION_DIR = os.path.join(REPO_ROOT, 'submodules', 'NumberPluralizationForm')

# The bundled English, as en.lproj lists a key's forms: `Items` has every form, as 142 keys there do.
BUNDLED_ENGLISH = {
    'Items_0': '%@ items (zero)',
    'Items_1': '%@ item',
    'Items_2': '%@ items (two)',
    'Items_3_10': '%@ items (few)',
    'Items_many': '%@ items (many)',
    'Items_any': '%@ items',
    'Plain': 'Plain',
}

HARNESS = r'''
#import <Foundation/Foundation.h>

static NSBundle *testBundle = nil;

NSBundle * _Nonnull getAppBundle(void) {
    return testBundle;
}

#include "PresentationStrings.m"

static _PresentationStringsComponent *makeComponent(NSDictionary *value) {
    if (value == nil || [value isKindOfClass:[NSNull class]]) {
        return nil;
    }
    return [[_PresentationStringsComponent alloc] initWithLanguageCode:value[@"languageCode"]
        localizedName:value[@"languageCode"] pluralizationRulesCode:nil dict:value[@"dict"]];
}

int main(int argc, const char **argv) {
    @autoreleasepool {
        testBundle = [NSBundle bundleWithPath:@(argv[1])];
        NSData *input = [NSData dataWithContentsOfFile:@(argv[2])];
        NSDictionary *spec = [NSJSONSerialization JSONObjectWithData:input options:0 error:nil];
        _PresentationStrings *strings = [[_PresentationStrings alloc]
            initWithPrimaryComponent:makeComponent(spec[@"primary"])
            secondaryComponent:makeComponent(spec[@"secondary"])
            groupingSeparator:@""];
        NSMutableArray *results = [[NSMutableArray alloc] init];
        for (NSArray *query in spec[@"queries"]) {
            [results addObject:getPluralized(strings, query[0], [query[1] intValue])];
        }
        NSData *output = [NSJSONSerialization dataWithJSONObject:results options:0 error:nil];
        fwrite(output.bytes, 1, output.length, stdout);
    }
    return 0;
}
'''


def _strings_file(entries):
    return ''.join('"{}" = "{}";\n'.format(key, value) for key, value in entries.items())


class PluralizedLookupTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.work = tempfile.mkdtemp(prefix='generate-strings-test-')
        bundle = os.path.join(cls.work, 'bundle')
        os.makedirs(os.path.join(bundle, 'en.lproj'))
        source = os.path.join(bundle, 'en.lproj', 'Localizable.strings')
        with open(source, 'w', encoding='utf-8') as f:
            f.write(_strings_file(BUNDLED_ENGLISH))
        include = os.path.join(cls.work, 'include')
        os.makedirs(os.path.join(include, 'PresentationStrings'))
        os.makedirs(os.path.join(include, 'AppBundle'))
        with open(os.path.join(include, 'AppBundle', 'AppBundle.h'), 'w') as f:
            f.write('#import <Foundation/Foundation.h>\nNSBundle * _Nonnull getAppBundle(void);\n')
        subprocess.run([
            'python3', os.path.join(GENERATE_STRINGS_DIR, 'GenerateStrings.py'),
            '--source', source,
            '--outImplementation', os.path.join(cls.work, 'PresentationStrings.m'),
            '--outHeader', os.path.join(include, 'PresentationStrings', 'PresentationStrings.h'),
            '--outData', os.path.join(bundle, 'PresentationStrings.data'),
        ], check=True, capture_output=True)
        harness = os.path.join(cls.work, 'harness.m')
        with open(harness, 'w') as f:
            f.write(HARNESS)
        cls.binary = os.path.join(cls.work, 'harness')
        subprocess.run([
            'xcrun', 'clang', '-fobjc-arc', '-framework', 'Foundation',
            '-Wno-everything',
            '-I', cls.work, '-I', include, '-I', os.path.join(PLURALIZATION_DIR, 'PublicHeaders'),
            harness, os.path.join(PLURALIZATION_DIR, 'Sources', 'NumberPluralizationForm.m'),
            '-o', cls.binary,
        ], check=True, capture_output=True)
        cls.bundle = bundle

    @classmethod
    def tearDownClass(cls):
        shutil.rmtree(cls.work, ignore_errors=True)

    def lookup(self, primary, queries, secondary=None):
        spec = os.path.join(self.work, 'spec.json')
        with open(spec, 'w', encoding='utf-8') as f:
            json.dump({'primary': primary, 'secondary': secondary, 'queries': queries}, f, ensure_ascii=False)
        output = subprocess.run([self.binary, self.bundle, spec], check=True, capture_output=True)
        return json.loads(output.stdout.decode('utf-8'))

    def test_a_form_the_pack_lacks_reads_the_packs_general_form_not_english(self):
        # A Russian pack with only one and other: 3 is "few" and 5 "many" in Russian, both missing.
        russian = {'languageCode': 'ru', 'dict': {'Items_1': '%@ штука', 'Items_any': '%@ штук'}}
        self.assertEqual(self.lookup(russian, [['Items', 3], ['Items', 5], ['Items', 1]]),
                         ['3 штук', '5 штук', '1 штука'])

    def test_the_packs_own_form_comes_first(self):
        russian = {'languageCode': 'ru', 'dict': {
            'Items_1': '%@ штука', 'Items_3_10': '%@ штуки', 'Items_many': '%@ штук', 'Items_any': '%@ штуки'}}
        self.assertEqual(self.lookup(russian, [['Items', 1], ['Items', 3], ['Items', 5], ['Items', 21]]),
                         ['1 штука', '3 штуки', '5 штук', '21 штука'])

    def test_a_key_the_pack_does_not_have_reads_the_bundled_english_as_before(self):
        # Untranslated: the bundled English's form for the language's rule, as the accessors always did.
        russian = {'languageCode': 'ru', 'dict': {'Other_any': '%@ других'}}
        self.assertEqual(self.lookup(russian, [['Items', 3], ['Items', 1], ['Items', 5]]),
                         ['3 items (few)', '1 item', '5 items (many)'])

    def test_the_base_languages_own_form_comes_before_the_general_form(self):
        # A custom pack (primary) over its base language (secondary): an exact form in either beats `_any`.
        custom = {'languageCode': 'ru', 'dict': {'Items_any': '%@ штучек'}}
        base = {'languageCode': 'ru', 'dict': {'Items_3_10': '%@ штуки', 'Items_any': '%@ штук'}}
        self.assertEqual(self.lookup(custom, [['Items', 3], ['Items', 5]], secondary=base),
                         ['3 штуки', '5 штучек'])

    def test_the_base_languages_general_form_comes_before_english(self):
        custom = {'languageCode': 'ru', 'dict': {}}
        base = {'languageCode': 'ru', 'dict': {'Items_any': '%@ штук'}}
        self.assertEqual(self.lookup(custom, [['Items', 3]], secondary=base), ['3 штук'])

    def test_english(self):
        english = {'languageCode': 'en', 'dict': {'Items_1': '%@ item', 'Items_any': '%@ items'}}
        self.assertEqual(self.lookup(english, [['Items', 1], ['Items', 0], ['Items', 7]]),
                         ['1 item', '0 items', '7 items'])

    def test_a_key_nowhere_reads_its_english_key(self):
        russian = {'languageCode': 'ru', 'dict': {}}
        self.assertEqual(self.lookup(russian, [['Missing', 5]]), ['Missing_any'])


if __name__ == '__main__':
    unittest.main()
