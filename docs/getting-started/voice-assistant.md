# Voice Assistant

The voice assistant is a feature that allows you to control your home using your voice. It is powered by the Home Assistant [voice control integration](https://www.home-assistant.io/voice_control/)

![The voice assistant card showing a spoken command and the answer from Home Assistant](/img/voice-assistant-2.webp)

## Enabling the Voice Assistant

First, you have to enable the voice assistant in the settings panel. You can do this by opening the menu and clicking on the settings button at the bottom of the side bar. Then, open the **Features** tab and click on the microphone button next to "Voice Assistant" to enable it.

::: warning
There is currently a problem with the app not being able to select the correct microphone after enabling the voice assistant. If you have problems with the voice assistant, try restarting the app.
:::

## Using the Voice Assistant

The voice assistant will constantly listen for the wake word you have selected in Home Assistant. When it hears the wake word, a card shows up in front of you, a little below eye level. Its orange bars follow your voice while it listens.

![The voice assistant card while it listens, with orange level bars](/img/voice-assistant-1.webp)

While the card says **Listening**, say your command. Once you pause, the card shows what it understood while Home Assistant works out an answer. Then it shows the answer under your words and speaks it out loud. A few seconds after the answer, the card closes. If it didn't understand anything, it says **Didn't catch that** and closes.

### Without the wake word

With [hand tracking](/getting-started/hand-tracking#palm-quick-actions), turn your left palm towards your face and press the microphone button between Map and Menu. The card shows right away: say your command. If you don't say anything within about 6 seconds, the assistant stops listening.

![The microphone button between Map and Menu on the left palm](/img/palm-quick-actions.webp)

This also works when your Home Assistant voice pipeline has no wake word engine set up.