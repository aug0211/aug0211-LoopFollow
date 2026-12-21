#!/bin/sh

#  mac-build-number.sh
#  LoopFollow
#
#  Fork: a Mac (Mac Catalyst) build of the app and of its widget extension gets its own build number
#  (CFBundleVersion): the minute it was built, as YYYYMMDD.HHMM. Every build otherwise has build
#  number 1, and a Mac keeps what it learned about the widget from the first build it saw, so it went
#  on showing that build's widget after a newer one replaced it. iPhone and watch builds keep their
#  numbers. Run by a build phase of each target, after its Info.plist is written and before it is signed.

[ "${IS_MACCATALYST}" = "YES" ] || exit 0

plist="${TARGET_BUILD_DIR}/${INFOPLIST_PATH}"
if [ ! -f "${plist}" ]; then
    echo "warning: Mac build number: no Info.plist at ${plist}"
    exit 0
fi

number=$(date +%Y%m%d.%H%M)
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion ${number}" "${plist}"
echo "Mac build number ${number} for ${PRODUCT_NAME}"
