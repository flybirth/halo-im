<?php

namespace app\service;

class MessageService
{
    const MSG_TYPE_TEXT = 1;
    const MSG_TYPE_IMAGE = 3;
    const MSG_TYPE_VOICE = 4;

    public static function buildTextMessage($text)
    {
        return [
            'type' => self::MSG_TYPE_TEXT,
            'data' => $text,
        ];
    }
}
