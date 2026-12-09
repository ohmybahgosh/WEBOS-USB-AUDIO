/* USB Audio: tinyalsa built without its plugin loader.  pcm_close still
 * calls this for the plugin's device node, which is always NULL here. */
#include "snd_card_plugin.h"
void snd_utils_close_dev_node(struct snd_node *node) { (void)node; }
