import json
import os
import subprocess
import sys

response = subprocess.run([os.environ["REAL_PROBE"], *sys.argv[1:]], stdout=subprocess.PIPE, check=True)
receipts = json.loads(response.stdout)
fault = os.environ["FAULT"]
for receipt in receipts:
    if fault == "commit":
        receipt["events"][3:5] = reversed(receipt["events"][3:5])
    elif fault == "order" and "closeRange" in receipt["rules"]:
        receipt["rules"].reverse()
    elif fault == "reopen" and sys.argv[2] == "reopen":
        receipt["reads"][1][0][1] = 777
    elif fault == "rehole" and "addHole" in receipt["rules"]:
        receipt["reads"][-1] = [[[9, 12]]]
    elif fault == "ghost" and "addHoleEverywhere" in receipt["rules"]:
        receipt["reads"][1][1].append(8)
    else:
        continue
    print("injected " + fault, file=sys.stderr)
    break
print(json.dumps(receipts))
